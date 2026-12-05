//! TLS transport for the Townsmith server (docs/83).
//!
//! This module is the transport foundation only. It loads an operator
//! certificate and key, builds a `rustls` server configuration with ALPN
//! `townsmith/1`, and accepts a plain [`TcpStream`] into a [`TlsStream`].
//!
//! Protocol v1 is unchanged: [`TlsStream`] implements [`Read`] and [`Write`]
//! and delegates framing to [`crate::protocol::read_frame`],
//! [`crate::protocol::read_json_frame`], and
//! [`crate::protocol::write_json_frame`]. Those helpers loop until a frame is
//! complete, so a frame split across TLS records (or TCP segments) is safe.
//!
//! [`crate::listen`] selects this transport when `--tls-cert`/`--tls-key` are
//! configured; without them the listener stays plaintext and byte-identical.
//! See [`TlsStream`] for the session-phase socket policy.

use std::fmt;
use std::fs;
use std::io::{self, Read, Write};
use std::net::{Shutdown, TcpStream};
use std::path::Path;
use std::sync::Arc;
use std::time::{Duration, Instant};

use serde::de::DeserializeOwned;
use serde::Serialize;

use crate::protocol::{self, FrameError};

/// ALPN protocol identifier offered and selected by both sides.
pub const ALPN_PROTOCOL: &[u8] = b"townsmith/1";

/// Maximum time allowed for the TLS handshake to complete.
pub const HANDSHAKE_TIMEOUT: Duration = Duration::from_secs(10);

/// Stable error codes for logs, smoke output, and tests.
pub mod codes {
    /// The certificate file is missing or cannot be read.
    pub const CERT_MISSING: &str = "tls.cert_missing";
    /// The private-key file is missing or cannot be read.
    pub const KEY_MISSING: &str = "tls.key_missing";
    /// The certificate PEM is malformed or contains no certificate.
    pub const CERT_INVALID: &str = "tls.cert_invalid";
    /// The private-key PEM is malformed or contains no supported key.
    pub const KEY_INVALID: &str = "tls.key_invalid";
    /// The private-key file grants group/other access; it must be `0600`.
    pub const KEY_INSECURE: &str = "tls.key_insecure";
    /// The private key does not match the leaf certificate.
    pub const KEY_MISMATCH: &str = "tls.key_mismatch";
    /// The TLS handshake failed or exceeded [`super::HANDSHAKE_TIMEOUT`].
    pub const HANDSHAKE_FAILED: &str = "tls.handshake_failed";
    /// A plaintext connection was rejected because TLS is required.
    pub const REQUIRED: &str = "tls.required";
}

/// Certificate/key loading or handshake failure. [`TlsError::code`] is stable.
#[derive(Debug)]
pub enum TlsError {
    CertMissing { path: String, source: io::Error },
    KeyMissing { path: String, source: io::Error },
    CertInvalid { message: String },
    KeyInvalid { message: String },
    KeyInsecure { path: String, mode: u32 },
    KeyMismatch { message: String },
    HandshakeFailed { message: String },
    Required,
}

impl TlsError {
    /// Stable machine-readable code.
    pub fn code(&self) -> &'static str {
        match self {
            TlsError::CertMissing { .. } => codes::CERT_MISSING,
            TlsError::KeyMissing { .. } => codes::KEY_MISSING,
            TlsError::CertInvalid { .. } => codes::CERT_INVALID,
            TlsError::KeyInvalid { .. } => codes::KEY_INVALID,
            TlsError::KeyInsecure { .. } => codes::KEY_INSECURE,
            TlsError::KeyMismatch { .. } => codes::KEY_MISMATCH,
            TlsError::HandshakeFailed { .. } => codes::HANDSHAKE_FAILED,
            TlsError::Required => codes::REQUIRED,
        }
    }

    /// Human-readable detail without the code prefix.
    pub fn message(&self) -> String {
        match self {
            TlsError::CertMissing { path, source } => {
                format!("cannot read TLS certificate at {path}: {source}")
            }
            TlsError::KeyMissing { path, source } => {
                format!("cannot read TLS private key at {path}: {source}")
            }
            TlsError::CertInvalid { message }
            | TlsError::KeyInvalid { message }
            | TlsError::KeyMismatch { message }
            | TlsError::HandshakeFailed { message } => message.clone(),
            TlsError::KeyInsecure { path, mode } => {
                format!("TLS private key at {path} has mode {mode:04o}; expected 0600 or stricter")
            }
            TlsError::Required => "plaintext connection rejected: TLS is required".to_string(),
        }
    }

    fn handshake_failed(message: impl Into<String>) -> Self {
        TlsError::HandshakeFailed {
            message: message.into(),
        }
    }
}

impl fmt::Display for TlsError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(formatter, "{}: {}", self.code(), self.message())
    }
}

impl std::error::Error for TlsError {
    fn source(&self) -> Option<&(dyn std::error::Error + 'static)> {
        match self {
            TlsError::CertMissing { source, .. } | TlsError::KeyMissing { source, .. } => {
                Some(source)
            }
            _ => None,
        }
    }
}

/// Reject a plaintext session when the operator requires TLS.
///
/// The follow-up listener wiring calls this before handing a stream to the
/// plaintext loop when `--require-tls` is set; the boolean keeps the guard
/// testable without a second listener mode.
pub fn require_tls(is_tls: bool) -> Result<(), TlsError> {
    if is_tls {
        Ok(())
    } else {
        Err(TlsError::Required)
    }
}

/// Require `0600` (no group/other bits) on the private key on Unix.
///
/// The key is the credential: a group/other-readable key lets any local user
/// impersonate the server, so it is rejected before the contents are read.
#[cfg(unix)]
fn ensure_key_private(path: &Path, metadata: &fs::Metadata) -> Result<(), TlsError> {
    use std::os::unix::fs::PermissionsExt;

    let mode = metadata.permissions().mode() & 0o777;
    if mode & 0o077 != 0 {
        return Err(TlsError::KeyInsecure {
            path: path.display().to_string(),
            mode,
        });
    }
    Ok(())
}

/// Non-Unix builds have no mode bits to check.
#[cfg(not(unix))]
fn ensure_key_private(_path: &Path, _metadata: &fs::Metadata) -> Result<(), TlsError> {
    Ok(())
}

/// Loaded server certificate, key, and ALPN configuration.
#[derive(Debug, Clone)]
pub struct TlsConfig {
    config: Arc<rustls::ServerConfig>,
}

impl TlsConfig {
    /// Load a PEM certificate chain and private key from disk.
    ///
    /// Any read failure (missing file, permissions, a directory path) is
    /// reported as [`codes::CERT_MISSING`] or [`codes::KEY_MISSING`]; parse
    /// failures use the `*_invalid` codes. On Unix the private key must be
    /// `0600` (or stricter); a group/other-accessible key is rejected with
    /// [`codes::KEY_INSECURE`] before it is read.
    pub fn from_paths(
        cert_path: impl AsRef<Path>,
        key_path: impl AsRef<Path>,
    ) -> Result<Self, TlsError> {
        let cert_path = cert_path.as_ref();
        let key_path = key_path.as_ref();
        let cert_pem = fs::read(cert_path).map_err(|source| TlsError::CertMissing {
            path: cert_path.display().to_string(),
            source,
        })?;
        let key_metadata = fs::metadata(key_path).map_err(|source| TlsError::KeyMissing {
            path: key_path.display().to_string(),
            source,
        })?;
        ensure_key_private(key_path, &key_metadata)?;
        let key_pem = fs::read(key_path).map_err(|source| TlsError::KeyMissing {
            path: key_path.display().to_string(),
            source,
        })?;
        Self::from_pem(&cert_pem, &key_pem)
    }

    /// Build a server configuration from in-memory PEM bytes.
    ///
    /// Supports TLS 1.2 and TLS 1.3, requires no client certificate, and
    /// advertises ALPN `townsmith/1`.
    pub fn from_pem(cert_pem: &[u8], key_pem: &[u8]) -> Result<Self, TlsError> {
        let mut cert_reader = io::BufReader::new(cert_pem);
        let certs = rustls_pemfile::certs(&mut cert_reader)
            .collect::<Result<Vec<_>, _>>()
            .map_err(|error| TlsError::CertInvalid {
                message: format!("cannot parse certificate PEM: {error}"),
            })?;
        if certs.is_empty() {
            return Err(TlsError::CertInvalid {
                message: "certificate PEM contains no certificate".to_string(),
            });
        }

        let mut key_reader = io::BufReader::new(key_pem);
        let key = rustls_pemfile::private_key(&mut key_reader)
            .map_err(|error| TlsError::KeyInvalid {
                message: format!("cannot parse private-key PEM: {error}"),
            })?
            .ok_or_else(|| TlsError::KeyInvalid {
                message: "private-key PEM contains no supported key".to_string(),
            })?;

        let provider = Arc::new(rustls::crypto::ring::default_provider());
        let mut config = rustls::ServerConfig::builder_with_provider(provider)
            .with_protocol_versions(&[&rustls::version::TLS13, &rustls::version::TLS12])
            .map_err(|error| TlsError::CertInvalid {
                message: format!("cannot enable TLS 1.2/TLS 1.3: {error}"),
            })?
            .with_no_client_auth()
            .with_single_cert(certs, key)
            .map_err(|error| match error {
                rustls::Error::InconsistentKeys(_) => TlsError::KeyMismatch {
                    message: "private key does not match the leaf certificate".to_string(),
                },
                other => TlsError::CertInvalid {
                    message: format!("cannot use certificate and key: {other}"),
                },
            })?;
        config.alpn_protocols = vec![ALPN_PROTOCOL.to_vec()];

        Ok(Self {
            config: Arc::new(config),
        })
    }

    /// Shared server configuration for additional accept paths.
    pub fn server_config(&self) -> Arc<rustls::ServerConfig> {
        Arc::clone(&self.config)
    }

    /// Complete the handshake on `stream` within [`HANDSHAKE_TIMEOUT`].
    ///
    /// Socket read/write timeouts are scoped to the handshake and cleared
    /// afterwards so later session I/O keeps its own policy.
    pub fn accept(&self, stream: TcpStream) -> Result<TlsStream, TlsError> {
        let connection = rustls::ServerConnection::new(Arc::clone(&self.config))
            .map_err(|error| TlsError::handshake_failed(format!("TLS setup failed: {error}")))?;
        let mut stream = rustls::StreamOwned::new(connection, stream);
        stream
            .sock
            .set_nodelay(true)
            .map_err(|error| TlsError::handshake_failed(format!("socket setup failed: {error}")))?;

        let deadline = Instant::now() + HANDSHAKE_TIMEOUT;
        while stream.conn.is_handshaking() {
            let remaining = deadline.saturating_duration_since(Instant::now());
            if remaining.is_zero() {
                return Err(TlsError::handshake_failed(format!(
                    "handshake did not complete within {} s",
                    HANDSHAKE_TIMEOUT.as_secs()
                )));
            }
            stream
                .sock
                .set_read_timeout(Some(remaining))
                .and_then(|()| stream.sock.set_write_timeout(Some(remaining)))
                .map_err(|error| {
                    TlsError::handshake_failed(format!("cannot set handshake deadline: {error}"))
                })?;
            stream.conn.complete_io(&mut stream.sock).map_err(|error| {
                TlsError::handshake_failed(format!("handshake failed: {error}"))
            })?;
        }

        stream
            .sock
            .set_read_timeout(None)
            .and_then(|()| stream.sock.set_write_timeout(None))
            .map_err(|error| {
                TlsError::handshake_failed(format!("cannot clear handshake deadline: {error}"))
            })?;

        Ok(TlsStream { stream })
    }
}

/// A negotiated server-side TLS stream that speaks protocol v1 framing.
pub struct TlsStream {
    stream: rustls::StreamOwned<rustls::ServerConnection, TcpStream>,
}

impl TlsStream {
    /// ALPN protocol selected during the handshake, if the peer offered one.
    pub fn negotiated_alpn(&self) -> Option<&[u8]> {
        self.stream.conn.alpn_protocol()
    }

    /// Negotiated protocol version, e.g. TLS 1.3.
    pub fn protocol_version(&self) -> Option<rustls::ProtocolVersion> {
        self.stream.conn.protocol_version()
    }

    /// Read one length-prefixed frame, tolerating partial reads.
    pub fn read_frame(&mut self) -> Result<Vec<u8>, FrameError> {
        protocol::read_frame(&mut self.stream)
    }

    /// Set the socket read timeout for the session phase.
    ///
    /// [`TlsConfig::accept`] clears both socket timeouts after the handshake so
    /// the session keeps its own I/O policy. The listener restores a short read
    /// timeout here so an idle session can re-check its outbound queue.
    pub fn set_read_timeout(&self, timeout: Option<Duration>) -> io::Result<()> {
        self.stream.sock.set_read_timeout(timeout)
    }

    /// Set the socket write timeout for the session phase.
    pub fn set_write_timeout(&self, timeout: Option<Duration>) -> io::Result<()> {
        self.stream.sock.set_write_timeout(timeout)
    }

    /// Stop the underlying socket in the requested direction.
    pub fn shutdown(&self, how: Shutdown) -> io::Result<()> {
        self.stream.sock.shutdown(how)
    }

    /// Read one JSON frame.
    pub fn read_json_frame<T: DeserializeOwned>(&mut self) -> Result<T, FrameError> {
        protocol::read_json_frame(&mut self.stream)
    }

    /// Write one JSON frame and flush it.
    pub fn write_json_frame<T: Serialize>(&mut self, message: &T) -> Result<(), FrameError> {
        protocol::write_json_frame(&mut self.stream, message)
    }
}

impl Read for TlsStream {
    fn read(&mut self, buffer: &mut [u8]) -> io::Result<usize> {
        self.stream.read(buffer)
    }
}

impl Write for TlsStream {
    fn write(&mut self, buffer: &[u8]) -> io::Result<usize> {
        self.stream.write(buffer)
    }

    fn flush(&mut self) -> io::Result<()> {
        self.stream.flush()
    }
}

#[cfg(test)]
mod tests {
    use std::net::{SocketAddr, TcpListener};
    use std::sync::Arc;

    use super::*;

    const LOCALHOST: &str = "localhost";

    fn self_signed(common_name: &str) -> (String, String) {
        let certified =
            rcgen::generate_simple_self_signed(vec![common_name.to_string()]).expect("rcgen");
        (certified.cert.pem(), certified.signing_key.serialize_pem())
    }

    fn client_stream(
        cert_pem: &str,
        address: SocketAddr,
    ) -> rustls::StreamOwned<rustls::ClientConnection, TcpStream> {
        let mut roots = rustls::RootCertStore::empty();
        for cert in rustls_pemfile::certs(&mut cert_pem.as_bytes()) {
            roots
                .add(cert.expect("test certificate"))
                .expect("add trust anchor");
        }
        let mut config = rustls::ClientConfig::builder_with_provider(Arc::new(
            rustls::crypto::ring::default_provider(),
        ))
        .with_protocol_versions(&[&rustls::version::TLS13, &rustls::version::TLS12])
        .expect("protocol versions")
        .with_root_certificates(roots)
        .with_no_client_auth();
        config.alpn_protocols = vec![ALPN_PROTOCOL.to_vec()];

        let server_name = rustls::pki_types::ServerName::try_from(LOCALHOST).expect("server name");
        let connection =
            rustls::ClientConnection::new(Arc::new(config), server_name).expect("client config");
        let socket = TcpStream::connect(address).expect("connect");
        socket.set_nodelay(true).expect("nodelay");
        rustls::StreamOwned::new(connection, socket)
    }

    #[test]
    fn from_paths_reports_missing_certificate() {
        let missing = std::env::temp_dir().join("townsmith-tls-missing-cert.pem");
        let error = TlsConfig::from_paths(&missing, "unused-key.pem").expect_err("missing cert");
        assert_eq!(error.code(), codes::CERT_MISSING);
    }

    #[test]
    fn from_paths_reports_unreadable_certificate() {
        // A directory exists but cannot be read as a PEM file.
        let error = TlsConfig::from_paths(std::env::temp_dir(), "unused-key.pem")
            .expect_err("unreadable cert");
        assert_eq!(error.code(), codes::CERT_MISSING);
    }

    #[test]
    fn from_paths_reports_missing_key() {
        let (cert_pem, _key_pem) = self_signed(LOCALHOST);
        let cert_path =
            std::env::temp_dir().join(format!("townsmith-tls-cert-{}.pem", std::process::id()));
        fs::write(&cert_path, cert_pem).expect("write cert");
        let missing_key = std::env::temp_dir().join("townsmith-tls-missing-key.pem");
        let result = TlsConfig::from_paths(&cert_path, &missing_key);
        let _ = fs::remove_file(&cert_path);
        let error = result.expect_err("missing key");
        assert_eq!(error.code(), codes::KEY_MISSING);
    }

    #[test]
    fn from_paths_rejects_insecure_key_mode() {
        #[cfg(unix)]
        {
            use std::os::unix::fs::PermissionsExt;

            let (cert_pem, key_pem) = self_signed(LOCALHOST);
            let dir =
                std::env::temp_dir().join(format!("townsmith-tls-key-mode-{}", std::process::id()));
            fs::create_dir_all(&dir).expect("temp dir");
            let cert_path = dir.join("cert.pem");
            let key_path = dir.join("key.pem");
            fs::write(&cert_path, cert_pem).expect("write cert");
            fs::write(&key_path, key_pem).expect("write key");

            fs::set_permissions(&key_path, fs::Permissions::from_mode(0o644)).expect("mode");
            let mode = fs::metadata(&key_path).expect("stat").permissions().mode() & 0o777;
            // Some filesystems ignore chmod; skip rather than fail falsely.
            if mode & 0o077 != 0 {
                let error = TlsConfig::from_paths(&cert_path, &key_path).expect_err("insecure key");
                assert_eq!(error.code(), codes::KEY_INSECURE);

                fs::set_permissions(&key_path, fs::Permissions::from_mode(0o600)).expect("mode");
                TlsConfig::from_paths(&cert_path, &key_path).expect("private key loads");
            }

            let _ = fs::remove_dir_all(&dir);
        }
    }

    #[test]
    fn from_pem_rejects_invalid_certificate() {
        let (_cert_pem, key_pem) = self_signed(LOCALHOST);
        let error = TlsConfig::from_pem(b"not a certificate", key_pem.as_bytes())
            .expect_err("invalid cert");
        assert_eq!(error.code(), codes::CERT_INVALID);
    }

    #[test]
    fn from_pem_rejects_empty_certificate_chain() {
        let (_cert_pem, key_pem) = self_signed(LOCALHOST);
        let error = TlsConfig::from_pem(b"", key_pem.as_bytes()).expect_err("empty cert");
        assert_eq!(error.code(), codes::CERT_INVALID);
    }

    #[test]
    fn from_pem_rejects_invalid_key() {
        let (cert_pem, _key_pem) = self_signed(LOCALHOST);
        let error =
            TlsConfig::from_pem(cert_pem.as_bytes(), b"not a key").expect_err("invalid key");
        assert_eq!(error.code(), codes::KEY_INVALID);
    }

    #[test]
    fn from_pem_rejects_mismatched_key() {
        let (cert_pem, _key_pem) = self_signed(LOCALHOST);
        let (_other_cert, other_key) = self_signed(LOCALHOST);
        let error = TlsConfig::from_pem(cert_pem.as_bytes(), other_key.as_bytes())
            .expect_err("mismatched key");
        assert_eq!(error.code(), codes::KEY_MISMATCH);
    }

    #[test]
    fn require_tls_rejects_plaintext() {
        assert!(require_tls(true).is_ok());
        let error = require_tls(false).expect_err("plaintext");
        assert_eq!(error.code(), codes::REQUIRED);
    }

    #[test]
    fn loopback_handshake_and_json_round_trip() {
        let (cert_pem, key_pem) = self_signed(LOCALHOST);
        let config =
            TlsConfig::from_pem(cert_pem.as_bytes(), key_pem.as_bytes()).expect("server config");
        let listener = TcpListener::bind("127.0.0.1:0").expect("bind");
        let address = listener.local_addr().expect("address");

        let server = std::thread::spawn(move || {
            let (socket, _) = listener.accept().expect("accept");
            let mut stream = config.accept(socket).expect("handshake");
            assert_eq!(stream.negotiated_alpn(), Some(ALPN_PROTOCOL));
            assert_eq!(
                stream.protocol_version(),
                Some(rustls::ProtocolVersion::TLSv1_3)
            );

            let request: serde_json::Value = stream.read_json_frame().expect("read frame");
            assert_eq!(request["type"], "ping");
            assert_eq!(request["n"], 1);
            stream
                .write_json_frame(&serde_json::json!({"type": "pong", "n": 2}))
                .expect("write frame");
        });

        let mut client = client_stream(&cert_pem, address);
        protocol::write_json_frame(&mut client, &serde_json::json!({"type": "ping", "n": 1}))
            .expect("client write");
        let reply: serde_json::Value = protocol::read_json_frame(&mut client).expect("client read");
        assert_eq!(reply["type"], "pong");
        assert_eq!(reply["n"], 2);
        assert_eq!(client.conn.alpn_protocol(), Some(ALPN_PROTOCOL));

        server.join().expect("server thread");
    }

    #[test]
    fn loopback_partial_frame_write_round_trip() {
        let (cert_pem, key_pem) = self_signed(LOCALHOST);
        let config =
            TlsConfig::from_pem(cert_pem.as_bytes(), key_pem.as_bytes()).expect("server config");
        let listener = TcpListener::bind("127.0.0.1:0").expect("bind");
        let address = listener.local_addr().expect("address");

        let server = std::thread::spawn(move || {
            let (socket, _) = listener.accept().expect("accept");
            let mut stream = config.accept(socket).expect("handshake");
            // One read_frame call must span the separate header/payload writes.
            let payload = stream.read_frame().expect("partial frame");
            serde_json::from_slice::<serde_json::Value>(&payload).expect("json")
        });

        let payload = serde_json::json!({"type": "ping", "padding": "x".repeat(4096)});
        let encoded = protocol::encode_json(&payload).expect("encode");
        let mut client = client_stream(&cert_pem, address);
        let header = u32::try_from(encoded.len())
            .expect("frame length")
            .to_be_bytes();
        client.write_all(&header).expect("header");
        client.flush().expect("flush header");
        client.write_all(&encoded).expect("payload");
        client.flush().expect("flush payload");

        let received = server.join().expect("server thread");
        assert_eq!(received, payload);
    }
}
