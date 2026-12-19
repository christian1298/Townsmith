//! TLS session loop (docs/83).
//!
//! One accepted socket runs the whole TLS session on its own thread: the
//! handshake happens before a connection id exists, then a polling loop drains
//! the outbound queue, reads one buffered frame, applies it, and queues the
//! responses. This mirrors [`super::serve_connection`] without a dedicated
//! writer thread, because a TLS stream is not splittable and the handshake
//! already owns the socket.
//!
//! The read timeout is short on purpose. [`rustls::StreamOwned`] has no
//! non-blocking split, so a bounded read lets the loop return to flush queued
//! responses and re-check the shared state. A partial frame survives a timeout
//! in [`FrameReader`], so a slow peer never loses framing.

use std::io::{self, Read};
use std::net::{Shutdown, TcpStream};
use std::sync::Arc;
use std::time::{Duration, Instant};

use crate::protocol::{codes, FrameError, MAX_FRAME_LEN};
use crate::tls::TlsConfig;

use super::outbound::{self, OutboundError, OutboundQueue};
use super::{
    autosave_world, deliver, save_world, session_ended, FrameSinkError, PreAuthPermit, SharedServer,
};

/// Read poll interval. A session wakes at least this often to flush its queue
/// and observe a closed socket.
const READ_POLL: Duration = Duration::from_millis(50);

/// Serve one accepted socket over TLS until it closes.
///
/// A failed handshake is counted and reported, then returns `Ok(0)`: no
/// connection id was issued, so the world, the registry, and the save path were
/// never touched and the accept loop keeps serving. Every other `Err` mirrors
/// [`super::serve_connection`] and ends the run with the accept loop's failure
/// path.
pub(super) fn serve(
    stream: TcpStream,
    shutdown_stream: TcpStream,
    tls: &TlsConfig,
    shared: &Arc<SharedServer>,
    mut permit: PreAuthPermit,
) -> io::Result<u64> {
    // Capture the peer before the TLS wrapper consumes the TCP stream so the
    // auth path can enforce IP bans on encrypted sessions too.
    let peer_ip = stream.peer_addr().map(|address| address.ip()).ok();
    let mut stream = match tls.accept(stream) {
        Ok(stream) => stream,
        Err(error) => {
            shared.record_attempt_failure(permit.ip());
            let failures = shared.record_handshake_failure();
            eprintln!(
                "SERVER_TLS status=error phase=handshake code={} message={} failures={failures}",
                error.code(),
                error.message()
            );
            return Ok(0);
        }
    };

    if let Err(error) = stream.set_read_timeout(Some(READ_POLL)) {
        eprintln!(
            "SERVER_SESSION status=end reason=tls_timeout_error code={} message={error}",
            codes::FRAME_IO
        );
        return Ok(0);
    }

    let (connection_id, queue) = {
        let mut world = shared.lock_world()?;
        let connection_id = world.open_connection();
        if let Some(ip) = peer_ip {
            world.set_session_ip(connection_id, ip);
        }
        let queue = Arc::new(
            OutboundQueue::new(outbound::DEFAULT_CAPACITY).expect("default capacity is non-zero"),
        );
        (connection_id, queue)
    };
    shared
        .registry
        .lock()
        .map_err(|_| io::Error::other("listen registry mutex poisoned"))?
        .register(connection_id, Arc::clone(&queue), shutdown_stream);

    let mut reader = FrameReader::default();
    let mut session_commands = 0u64;
    let mut outbound: Option<OutboundError> = None;
    let mut write_failed = false;
    let mut fatal: Option<io::Error> = None;

    'session: loop {
        if permit.expired() {
            break;
        }
        // Flush everything queued by the previous iteration before waiting for
        // more input. The poll below blocks only when there is nothing to do.
        while let Some(frame) = queue.pop() {
            if let Err(error) = write_frame(&mut stream, &frame) {
                eprintln!(
                    "SERVER_SESSION status=end reason=write_error code={} message={error}",
                    codes::FRAME_IO
                );
                write_failed = true;
                break 'session;
            }
        }

        let payload = match reader.poll(&mut stream, permit.deadline()) {
            Ok(Some(payload)) => payload,
            // A timeout leaves any partial frame buffered; loop to flush.
            Ok(None) => continue,
            // A clean EOF at the frame boundary: the client closed without
            // `disconnect`.
            Err(FrameError::Truncated { actual: 0, .. }) => break,
            Err(FrameError::Io(error)) if session_ended(&error) => break,
            Err(error) => {
                eprintln!(
                    "SERVER_PROTOCOL status=error code={} message={}",
                    error.code(),
                    error.message()
                );
                break;
            }
        };
        session_commands += 1;

        let step = if permit.held() && shared.attempt_limited(permit.ip()) {
            super::rate_limited_step()
        } else {
            match shared.apply_frame(connection_id, &payload) {
                Ok(step) => step,
                Err(error) => {
                    fatal = Some(error);
                    break;
                }
            }
        };
        if step.failed_attempt {
            shared.record_attempt_failure(permit.ip());
        }
        if step.authenticated {
            permit.release();
        }

        if let Err(error) = deliver(shared, connection_id, &step, &queue) {
            outbound = match &error {
                FrameSinkError::Outbound(error) => Some(*error),
                FrameSinkError::Write(_) => None,
            };
            eprintln!(
                "SERVER_SESSION status=end reason={} code={} message={}",
                if outbound.is_some() {
                    "outbound_error"
                } else {
                    "write_error"
                },
                error.code(),
                error.message()
            );
            break;
        }

        if step.closed {
            // Flush the final responses (at least `goodbye`) before leaving.
            // The plaintext path has a writer thread that drains the queue;
            // this loop owns the stream, so breaking here would drop them.
            while let Some(frame) = queue.pop() {
                if let Err(error) = write_frame(&mut stream, &frame) {
                    eprintln!(
                        "SERVER_SESSION status=end reason=write_error code={} message={error}",
                        codes::FRAME_IO
                    );
                    write_failed = true;
                    break;
                }
            }
            break;
        }

        if step.advanced {
            if let Err(error) = autosave_world(shared) {
                fatal = Some(error);
                break;
            }
        }
    }

    if permit.expired() {
        shared.record_attempt_failure(permit.ip());
    }

    // No new chat pushes reach this connection once it leaves the registry.
    if let Ok(mut registry) = shared.registry.lock() {
        registry.remove(connection_id);
    }
    // No more responses can be produced, whatever ended the session.
    queue.close();

    if outbound.is_some() || write_failed || fatal.is_some() {
        // Do not wait for a peer that is not reading: stop both directions.
        // Frames already queued may be lost here, which is the documented
        // backpressure close path.
        let _ = stream.shutdown(Shutdown::Both);
    }

    match shared.lock_world() {
        Ok(mut world) => world.close_connection(connection_id),
        Err(error) => {
            if fatal.is_none() {
                fatal = Some(error);
            }
        }
    }

    // A port probe (or any connect with no command frame) has nothing to
    // persist. Saving it would rotate the backup and rewrite an identical file
    // for every health check.
    if session_commands > 0 && fatal.is_none() {
        if let Err(error) = save_world(shared, "disconnect") {
            fatal = Some(error);
        }
    }

    if let Some(error) = fatal {
        return Err(error);
    }
    Ok(session_commands)
}

/// Write one length-prefixed frame and flush it.
fn write_frame(stream: &mut impl io::Write, frame: &[u8]) -> io::Result<()> {
    stream.write_all(frame)?;
    stream.flush()
}

/// Buffered frame reader that survives a read timeout.
///
/// [`protocol::read_frame`] treats a timeout as an error, which would lose a
/// half-read header or payload. This reader keeps every byte it has accepted
/// and only returns a frame once the complete length-prefixed payload is
/// buffered. `Ok(None)` means "no frame yet, try again later".
#[derive(Default)]
struct FrameReader {
    buffer: Vec<u8>,
}

impl FrameReader {
    fn poll(
        &mut self,
        stream: &mut impl Read,
        deadline: Option<Instant>,
    ) -> Result<Option<Vec<u8>>, FrameError> {
        loop {
            if deadline.is_some_and(|deadline| Instant::now() >= deadline) {
                return Err(FrameError::Io(io::Error::new(
                    io::ErrorKind::TimedOut,
                    "pre-auth deadline expired",
                )));
            }
            if let Some(frame) = self.take_frame()? {
                return Ok(Some(frame));
            }

            let mut chunk = [0u8; 8192];
            match stream.read(&mut chunk) {
                Ok(0) => return Err(self.truncated()),
                Ok(count) => self.buffer.extend_from_slice(&chunk[..count]),
                Err(error) if error.kind() == io::ErrorKind::Interrupted => continue,
                Err(error)
                    if matches!(
                        error.kind(),
                        io::ErrorKind::WouldBlock | io::ErrorKind::TimedOut
                    ) =>
                {
                    return Ok(None);
                }
                Err(error) => return Err(FrameError::Io(error)),
            }
        }
    }

    /// Remove one complete frame from the buffer, if there is one.
    fn take_frame(&mut self) -> Result<Option<Vec<u8>>, FrameError> {
        if self.buffer.len() < 4 {
            return Ok(None);
        }
        let header = [
            self.buffer[0],
            self.buffer[1],
            self.buffer[2],
            self.buffer[3],
        ];
        let length = u32::from_be_bytes(header) as usize;
        if length == 0 {
            return Err(FrameError::ZeroLength);
        }
        if length > MAX_FRAME_LEN {
            return Err(FrameError::Oversized { len: length });
        }
        let total = 4 + length;
        if self.buffer.len() < total {
            return Ok(None);
        }
        let payload = self.buffer[4..total].to_vec();
        self.buffer.drain(..total);
        Ok(Some(payload))
    }

    /// EOF at the current framing position.
    fn truncated(&self) -> FrameError {
        if self.buffer.len() < 4 {
            FrameError::Truncated {
                expected: 4,
                actual: self.buffer.len(),
            }
        } else {
            let length = u32::from_be_bytes([
                self.buffer[0],
                self.buffer[1],
                self.buffer[2],
                self.buffer[3],
            ]) as usize;
            FrameError::Truncated {
                expected: length,
                actual: self.buffer.len() - 4,
            }
        }
    }
}
