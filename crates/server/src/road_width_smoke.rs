//! Deterministic end-to-end smoke for the authoritative `set_road_width`
//! command.
//!
//! Drives one [`crate::world::ServerWorld`] through the documented outcomes:
//! place a road, resize it with id/endpoints/tier/direction preserved,
//! idempotent same-width repeat, invalid/unknown refusals without mutation,
//! editing while paused (D-021), Viewer refusal, and save/reload with the new
//! width. It uses no network, no wall clock, and no fixed absolute paths.

use core_city::road::RoadTier;

use crate::protocol::{ClientCommand, RoadView, ServerMessage, LOOPBACK_SEED, PROTOCOL_VERSION};
use crate::world::{ClientRole, ServerWorld, WORLD_ROAD_WIDTH_M};

/// Outcome of [`run_road_width_smoke`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RoadWidthSmokeReport {
    /// The smoke road was placed with the server default width.
    pub placed: bool,
    /// The width change updated only width/tick/checksums and kept the result
    /// and stored segment fields consistent.
    pub updated: bool,
    /// Repeating the current width was a no-op success.
    pub idempotent: bool,
    /// Invalid widths/ids and the unknown road id refused without mutation.
    pub refused: bool,
    /// A Mayor could resize a road while the world was paused.
    pub paused: bool,
    /// A Viewer was refused without mutation.
    pub unauthorized: bool,
    /// The save file carried the new width and preserved metadata.
    pub save: bool,
    /// The reloaded world matched the in-memory world and checksum.
    pub reload: bool,
    /// Final world checksum after the reload.
    pub checksum: String,
}

struct TempDir(std::path::PathBuf);

impl TempDir {
    fn new(label: &str) -> Result<Self, String> {
        static COUNTER: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
        let unique = COUNTER.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        let path = std::env::temp_dir().join(format!(
            "townsmith-server-road-width-{label}-{}-{unique}",
            std::process::id()
        ));
        let _ = std::fs::remove_dir_all(&path);
        std::fs::create_dir_all(&path).map_err(|error| error.to_string())?;
        Ok(Self(path))
    }

    fn path(&self) -> &std::path::Path {
        &self.0
    }
}

impl Drop for TempDir {
    fn drop(&mut self) {
        let _ = std::fs::remove_dir_all(&self.0);
    }
}

fn hello() -> ClientCommand {
    ClientCommand::Hello {
        protocol_version: PROTOCOL_VERSION,
        content_hash: "0123456789abcdef".repeat(4),
        player_name: "mayor".to_string(),
    }
}

fn set_width(road_id: u64, width_m: u8) -> ClientCommand {
    ClientCommand::SetRoadWidth { road_id, width_m }
}

fn rejection_code(message: &ServerMessage) -> Option<&str> {
    match message {
        ServerMessage::Reject { code, .. } => Some(code.as_str()),
        _ => None,
    }
}

fn width_result(message: &ServerMessage) -> Option<(u64, u64, u8, bool, String, String, RoadView)> {
    match message {
        ServerMessage::SetRoadWidthResult {
            tick,
            road_id,
            width_m,
            changed,
            road_checksum,
            world_checksum,
            road,
        } => Some((
            *tick,
            *road_id,
            *width_m,
            *changed,
            road_checksum.clone(),
            world_checksum.clone(),
            *road,
        )),
        _ => None,
    }
}

/// Run the deterministic authoritative road-width smoke.
///
/// # Errors
///
/// Returns a human-readable failure for the first broken expectation or
/// filesystem error. The temporary directory is removed on the way out.
pub fn run_road_width_smoke() -> Result<RoadWidthSmokeReport, String> {
    let save_dir = TempDir::new("save")?;
    let mut world = ServerWorld::with_role(LOOPBACK_SEED, ClientRole::Mayor);
    match world.apply(&hello()) {
        ServerMessage::Welcome { .. } => {}
        other => return Err(format!("hello was rejected: {other:?}")),
    }
    match world.apply(&ClientCommand::PlaceRoad {
        start: [0, 0],
        end: [8, 0],
    }) {
        ServerMessage::Snapshot { .. } => {}
        other => return Err(format!("place_road was rejected: {other:?}")),
    }
    let placed = world.roads.roads.len() == 1
        && world.roads.roads[0].id == 1
        && world.roads.roads[0].width_m == WORLD_ROAD_WIDTH_M;
    if !placed {
        return Err("the smoke road was not placed with the default width".to_string());
    }

    // Pin non-default metadata so the resize proves it is preserved.
    let id = world.roads.roads[0].id;
    world
        .roads
        .set_tier(id, RoadTier::Paved)
        .map_err(|error| format!("set tier: {error}"))?;
    world
        .roads
        .set_one_way(id, true)
        .map_err(|error| format!("set one way: {error}"))?;
    let original = world.roads.roads[0].clone();
    let tick_before = world.tick;
    let checksum_before = world.checksum();
    let road_checksum_before = format!("{:016x}", world.roads.checksum());
    let balance_before = world.economy.balance;
    let next_id_before = world.roads.next_id;

    let resized = world.apply(&set_width(id, 12));
    let updated = match width_result(&resized) {
        Some((tick, road_id, width_m, changed, road_checksum, world_checksum, road)) => {
            tick == tick_before + 1
                && road_id == id
                && width_m == 12
                && changed
                && road_checksum == format!("{:016x}", world.roads.checksum())
                && world_checksum == world.checksum()
                && road_checksum != road_checksum_before
                && world_checksum != checksum_before
                && road
                    == RoadView {
                        id,
                        start: original.start,
                        end: original.end,
                        width_m: 12,
                        one_way: true,
                    }
        }
        None => false,
    };
    let updated = updated
        && world.roads.roads.len() == 1
        && world.roads.roads[0].id == id
        && world.roads.roads[0].start == original.start
        && world.roads.roads[0].end == original.end
        && world.roads.roads[0].width_m == 12
        && world.roads.roads[0].tier == RoadTier::Paved
        && world.roads.roads[0].one_way
        && world.roads.next_id == next_id_before
        && world.economy.balance == balance_before
        && world.checksum() != checksum_before;
    if !updated {
        return Err(format!(
            "valid road width change failed invariants: {resized:?}"
        ));
    }
    let tick_after_update = world.tick;
    let checksum_after_update = world.checksum();
    let road_checksum_after_update = format!("{:016x}", world.roads.checksum());

    // Repeating the current width is an idempotent success.
    let repeat = world.apply(&set_width(id, 12));
    let idempotent = matches!(
        width_result(&repeat),
        Some((tick, road_id, 12, false, road_checksum, world_checksum, road))
            if tick == tick_after_update
                && road_id == id
                && road_checksum == road_checksum_after_update
                && world_checksum == checksum_after_update
                && road
                    == RoadView {
                        id,
                        start: original.start,
                        end: original.end,
                        width_m: 12,
                        one_way: true,
                    }
    ) && world.tick == tick_after_update
        && world.checksum() == checksum_after_update
        && format!("{:016x}", world.roads.checksum()) == road_checksum_after_update;
    if !idempotent {
        return Err(format!(
            "repeat width change was not idempotent: {repeat:?}"
        ));
    }

    let state_before_refusals = (world.tick, world.checksum(), world.roads.clone());
    for (command, expected) in [
        (
            set_width(9_999, 12),
            crate::protocol::codes::ROAD_UNKNOWN_ID,
        ),
        (set_width(id, 1), crate::protocol::codes::ROAD_INVALID_WIDTH),
        (
            set_width(id, 25),
            crate::protocol::codes::ROAD_INVALID_WIDTH,
        ),
        (set_width(0, 12), crate::protocol::codes::ROAD_INVALID_ID),
    ] {
        let response = world.apply(&command);
        if rejection_code(&response) != Some(expected)
            || (world.tick, world.checksum(), world.roads.clone()) != state_before_refusals
        {
            return Err(format!(
                "invalid width probe failed: command={command:?} response={response:?}"
            ));
        }
    }
    let refused = true;

    // Editing continues while paused (D-021).
    world.set_role(ClientRole::Admin);
    let paused_snapshot = world.apply(&ClientCommand::TimeControl {
        action: crate::protocol::TimeAction::Pause,
    });
    if !matches!(
        paused_snapshot,
        ServerMessage::Snapshot { paused: true, .. }
    ) || !world.paused
    {
        return Err(format!(
            "could not pause the smoke world: {paused_snapshot:?}"
        ));
    }
    world.set_role(ClientRole::Mayor);
    let paused_tick = world.tick;
    let paused_checksum = world.checksum();
    let paused_response = world.apply(&set_width(id, 16));
    let paused = match width_result(&paused_response) {
        Some((tick, road_id, 16, true, _, world_checksum, road)) => {
            tick == paused_tick + 1
                && road_id == id
                && road.width_m == 16
                && world_checksum == world.checksum()
                && world_checksum != paused_checksum
                && world.paused
                && world.roads.roads[0].width_m == 16
        }
        _ => false,
    };
    if !paused {
        return Err(format!(
            "paused road width change failed: {paused_response:?}"
        ));
    }

    let state_before_viewer = (world.tick, world.checksum(), world.roads.clone());
    world.set_role(ClientRole::Viewer);
    let denied = world.apply(&set_width(id, 20));
    world.set_role(ClientRole::Mayor);
    let unauthorized = rejection_code(&denied) == Some(crate::world::codes::FORBIDDEN)
        && (world.tick, world.checksum(), world.roads.clone()) == state_before_viewer;
    if !unauthorized {
        return Err(format!(
            "unauthorized width change was not refused: {denied:?}"
        ));
    }

    let save_path = save_dir.path().join("world.json");
    world
        .save_to(&save_path)
        .map_err(|error| format!("save: {error}"))?;
    let save_json =
        std::fs::read_to_string(&save_path).map_err(|error| format!("read save: {error}"))?;
    let save = save_path.is_file()
        && save_json.contains("\"width_m\": 16")
        && world.roads.roads[0].width_m == 16
        && world.roads.roads[0].tier == RoadTier::Paved
        && world.roads.roads[0].one_way;
    if !save {
        return Err("the save did not carry the resized road".to_string());
    }

    let loaded = ServerWorld::load_from(&save_path).map_err(|error| format!("load: {error}"))?;
    let loaded_world = loaded.world;
    let reload = loaded_world.checksum() == world.checksum()
        && loaded_world.roads == world.roads
        && loaded_world.economy == world.economy
        && loaded_world.roads.roads.len() == 1
        && loaded_world.roads.roads[0].id == id
        && loaded_world.roads.roads[0].width_m == 16
        && loaded_world.roads.roads[0].tier == RoadTier::Paved
        && loaded_world.roads.roads[0].one_way;
    if !reload {
        return Err("the reloaded world does not match the resized save".to_string());
    }

    Ok(RoadWidthSmokeReport {
        placed,
        updated,
        idempotent,
        refused,
        paused,
        unauthorized,
        save,
        reload,
        checksum: loaded_world.checksum(),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn road_width_smoke_is_deterministic() {
        let first = run_road_width_smoke().expect("first smoke");
        assert!(
            first.placed
                && first.updated
                && first.idempotent
                && first.refused
                && first.paused
                && first.unauthorized
                && first.save
                && first.reload
        );
        assert_eq!(first.checksum.len(), 16);
        assert!(first.checksum.bytes().all(|byte| byte.is_ascii_hexdigit()));
        let second = run_road_width_smoke().expect("second smoke");
        assert_eq!(first, second);
    }
}
