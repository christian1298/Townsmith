//! Deterministic end-to-end smoke for the authoritative
//! `set_workshop_recipe` command.
//!
//! Builds one tiny `.tsbp` fixture, places three buildings in a temporary
//! content-addressed library, seeds an industry store with a planks workshop
//! and a non-workshop farm, and drives one [`crate::world::ServerWorld`]
//! through the documented outcomes: switch, idempotent same-recipe refusal,
//! invalid/unknown refusals without mutation, editing while paused (D-021),
//! Viewer refusal, content-read-only freeze, and save/reload with the switched
//! recipe. It uses no network, no wall clock, and no fixed absolute paths.

use core_city::industry::{IndustryKind, IndustryStore};

use crate::placement::{write_placement_fixture, PLACEMENT_SMOKE_SEED};
use crate::protocol::{ClientCommand, ServerMessage, PROTOCOL_VERSION};
use crate::world::{ClientRole, ServerWorld};

/// Outcome of [`run_recipe_smoke`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RecipeSmokeReport {
    /// Three smoke placements and the seeded industry store were prepared.
    pub placed: bool,
    /// The recipe switch updated only the industry recipe/tick/checksums.
    pub updated: bool,
    /// Repeating the current recipe refused idempotently without mutation.
    pub idempotent: bool,
    /// Invalid and unknown recipe/site probes refused without mutation.
    pub refused: bool,
    /// A Mayor could switch a recipe while the world was paused.
    pub paused: bool,
    /// A Viewer was refused without mutation.
    pub unauthorized: bool,
    /// The content-read-only freeze refused without mutation.
    pub readonly: bool,
    /// The save file carried the industry store and switched recipe.
    pub save: bool,
    /// The reloaded world matched the in-memory world and checksum.
    pub reload: bool,
    /// Final world checksum after the reload.
    pub checksum: String,
}

/// Outcome of [`write_recipe_fixture`].
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct RecipeFixtureReport {
    /// Number of authoritative placements stored in the fixture save.
    pub placed: usize,
    /// Number of seeded industry sites.
    pub sites: usize,
    /// Number of seeded workshop sites.
    pub workshops: usize,
    /// Deterministic world checksum of the fixture save.
    pub checksum: String,
}

struct TempDir(std::path::PathBuf);

impl TempDir {
    fn new(label: &str) -> Result<Self, String> {
        static COUNTER: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);
        let unique = COUNTER.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        let path = std::env::temp_dir().join(format!(
            "townsmith-server-recipe-{label}-{}-{unique}",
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

fn place(hash: &str, x: f64, z: f64) -> ClientCommand {
    ClientCommand::PlaceBlueprint {
        blueprint_hash: hash.to_string(),
        x,
        z,
        rotation: 0,
    }
}

fn set_recipe(placement_id: u64, recipe_id: &str) -> ClientCommand {
    ClientCommand::SetWorkshopRecipe {
        placement_id,
        recipe_id: recipe_id.to_string(),
    }
}

fn rejection_code(message: &ServerMessage) -> Option<&str> {
    match message {
        ServerMessage::Reject { code, .. } => Some(code.as_str()),
        _ => None,
    }
}

fn placement_id(message: &ServerMessage) -> Option<u64> {
    match message {
        ServerMessage::PlaceBlueprintResult { placement_id, .. } => Some(*placement_id),
        _ => None,
    }
}

/// Write a deterministic dev-only save fixture with three placements and an
/// industry store: placement 1 is a `planks` workshop, placement 2 is a farm
/// (non-workshop), and placement 3 has no industry site.
///
/// The fixture is built through the public authoritative placement commands in
/// a throwaway library and saved through the normal atomic save path. The
/// temporary library is removed before returning and no server-local path is
/// written into the save. `save_path` must be absolute. This is a development
/// smoke helper behind `--recipe-fixture`, not a production world generator.
///
/// # Errors
///
/// Returns a human-readable failure for a relative path, filesystem error, or
/// rejected placement/save.
pub fn write_recipe_fixture(save_path: &std::path::Path) -> Result<RecipeFixtureReport, String> {
    if !save_path.is_absolute() {
        return Err(format!(
            "recipe fixture save path must be absolute, got `{}`",
            save_path.display()
        ));
    }
    if let Some(parent) = save_path.parent() {
        std::fs::create_dir_all(parent)
            .map_err(|error| format!("create fixture parent {}: {error}", parent.display()))?;
    }
    let library_dir = TempDir::new("fixture-library")?;
    let hash = write_placement_fixture(library_dir.path())?;

    let mut world = ServerWorld::with_role(PLACEMENT_SMOKE_SEED, ClientRole::Mayor);
    world
        .set_blueprint_library(library_dir.path().to_path_buf())
        .map_err(|error| format!("configure fixture library: {error}"))?;
    match world.apply(&hello()) {
        ServerMessage::Welcome { .. } => {}
        other => return Err(format!("fixture hello was rejected: {other:?}")),
    }
    let mut ids = Vec::new();
    for (x, z) in [(0.0, 0.0), (32.0, 0.0), (64.0, 0.0)] {
        let placed = world.apply(&ClientCommand::PlaceBlueprint {
            blueprint_hash: hash.clone(),
            x,
            z,
            rotation: 0,
        });
        let Some(id) = placement_id(&placed) else {
            return Err(format!("fixture placement was rejected: {placed:?}"));
        };
        ids.push(id);
    }
    let mut industry = IndustryStore::new(PLACEMENT_SMOKE_SEED);
    industry
        .add_workshop_site(ids[0], "planks")
        .map_err(|error| format!("seed fixture workshop: {error}"))?;
    industry
        .add_site(ids[1], IndustryKind::Farm)
        .map_err(|error| format!("seed fixture farm: {error}"))?;
    world.industry = Some(industry);
    world
        .save_to(save_path)
        .map_err(|error| format!("save fixture: {error}"))?;

    let sites = world.industry.as_ref().map_or(0, IndustryStore::site_count);
    let workshops = world.industry.as_ref().map_or(0, |store| {
        store
            .sites
            .values()
            .filter(|site| site.kind.is_workshop())
            .count()
    });
    Ok(RecipeFixtureReport {
        placed: world
            .placements
            .as_ref()
            .map_or(0, |store| store.placements.len()),
        sites,
        workshops,
        checksum: world.checksum(),
    })
}

/// Run the deterministic authoritative workshop-recipe smoke.
///
/// # Errors
///
/// Returns a human-readable failure for the first broken expectation or
/// filesystem error. Both temporary directories are removed on the way out.
pub fn run_recipe_smoke() -> Result<RecipeSmokeReport, String> {
    let library_dir = TempDir::new("library")?;
    let save_dir = TempDir::new("save")?;
    let hash = write_placement_fixture(library_dir.path())?;

    let mut world = ServerWorld::with_role(PLACEMENT_SMOKE_SEED, ClientRole::Mayor);
    world
        .set_blueprint_library(library_dir.path().to_path_buf())
        .map_err(|error| format!("configure library: {error}"))?;
    match world.apply(&hello()) {
        ServerMessage::Welcome { .. } => {}
        other => return Err(format!("hello was rejected: {other:?}")),
    }
    let mut ids = Vec::new();
    for x in [0.0, 32.0, 64.0] {
        let placed = world.apply(&place(&hash, x, 0.0));
        let Some(id) = placement_id(&placed) else {
            return Err(format!("placement was rejected: {placed:?}"));
        };
        ids.push(id);
    }
    let workshop_id = ids[0];
    let farm_id = ids[1];
    let no_site_id = ids[2];
    let mut industry = IndustryStore::new(PLACEMENT_SMOKE_SEED);
    industry
        .add_workshop_site(workshop_id, "planks")
        .map_err(|error| format!("seed workshop site: {error}"))?;
    industry
        .add_site(farm_id, IndustryKind::Farm)
        .map_err(|error| format!("seed farm site: {error}"))?;
    world.industry = Some(industry);
    let placed = world
        .placements
        .as_ref()
        .is_some_and(|store| store.placements.len() == 3)
        && world
            .industry
            .as_ref()
            .is_some_and(|store| store.site_count() == 2);
    if !placed {
        return Err("the smoke placements or industry sites were not stored".to_string());
    }

    let tick_before = world.tick;
    let checksum_before = world.checksum();
    let industry_checksum_before = format!(
        "{:016x}",
        world.industry.as_ref().expect("industry").checksum()
    );
    let balance_before = world.economy.balance;
    let placement_checksum_before = format!(
        "{:016x}",
        world.placements.as_ref().expect("placements").checksum()
    );

    let switched = world.apply(&set_recipe(workshop_id, "clothing"));
    let updated = match &switched {
        ServerMessage::SetWorkshopRecipeResult {
            tick,
            placement_id,
            recipe_id,
            recipe_name,
            site_count,
            workshop_sites,
            industry_checksum,
            world_checksum,
        } => {
            *tick == tick_before + 1
                && *placement_id == workshop_id
                && recipe_id == "clothing"
                && recipe_name == "Clothing"
                && *site_count == 2
                && *workshop_sites == 1
                && *industry_checksum
                    == format!(
                        "{:016x}",
                        world.industry.as_ref().expect("industry").checksum()
                    )
                && *industry_checksum != industry_checksum_before
                && *world_checksum == world.checksum()
                && *world_checksum != checksum_before
                && world.economy.balance == balance_before
                && format!(
                    "{:016x}",
                    world.placements.as_ref().expect("placements").checksum()
                ) == placement_checksum_before
                && world
                    .industry
                    .as_ref()
                    .and_then(|store| store.site(workshop_id))
                    .and_then(|site| site.recipe())
                    == Some(core_city::Recipe::CLOTHING)
        }
        _ => false,
    };
    if !updated {
        return Err(format!(
            "valid recipe switch failed invariants: {switched:?}"
        ));
    }
    let tick_after_update = world.tick;
    let checksum_after_update = world.checksum();
    let industry_after_update = world.industry.clone();

    let repeat = world.apply(&set_recipe(workshop_id, "clothing"));
    let repeat_again = world.apply(&set_recipe(workshop_id, "clothing"));
    let idempotent = rejection_code(&repeat) == Some(crate::protocol::codes::RECIPE_SAME)
        && rejection_code(&repeat_again) == Some(crate::protocol::codes::RECIPE_SAME)
        && world.tick == tick_after_update
        && world.checksum() == checksum_after_update
        && world.industry == industry_after_update;
    if !idempotent {
        return Err(format!(
            "repeat recipe switch was not idempotent: first={repeat:?} second={repeat_again:?}"
        ));
    }

    let state_before_refusals = (
        world.tick,
        world.checksum(),
        world.industry.clone(),
        format!(
            "{:016x}",
            world.placements.as_ref().expect("placements").checksum()
        ),
    );
    for (command, expected) in [
        (
            set_recipe(workshop_id, "nope"),
            crate::protocol::codes::RECIPE_UNKNOWN,
        ),
        (
            set_recipe(farm_id, "planks"),
            crate::protocol::codes::RECIPE_NOT_WORKSHOP,
        ),
        (
            set_recipe(no_site_id, "clothing"),
            crate::protocol::codes::RECIPE_UNKNOWN_SITE,
        ),
        (
            set_recipe(0, "clothing"),
            crate::protocol::codes::RECIPE_INVALID_PLACEMENT,
        ),
        (
            set_recipe(workshop_id, " "),
            crate::protocol::codes::RECIPE_INVALID_ID,
        ),
        (
            set_recipe(9_999, "clothing"),
            crate::protocol::codes::RECIPE_UNKNOWN_PLACEMENT,
        ),
    ] {
        let response = world.apply(&command);
        if rejection_code(&response) != Some(expected)
            || (
                world.tick,
                world.checksum(),
                world.industry.clone(),
                format!(
                    "{:016x}",
                    world.placements.as_ref().expect("placements").checksum()
                ),
            ) != state_before_refusals
        {
            return Err(format!(
                "recipe refusal probe failed: command={command:?} response={response:?}"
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
    let paused_response = world.apply(&set_recipe(workshop_id, "planks"));
    let paused = match &paused_response {
        ServerMessage::SetWorkshopRecipeResult {
            tick,
            placement_id,
            recipe_id,
            world_checksum,
            ..
        } => {
            *tick == paused_tick + 1
                && *placement_id == workshop_id
                && recipe_id == "planks"
                && *world_checksum == world.checksum()
                && *world_checksum != paused_checksum
                && world.paused
                && world
                    .industry
                    .as_ref()
                    .and_then(|store| store.site(workshop_id))
                    .and_then(|site| site.recipe())
                    == Some(core_city::Recipe::PLANKS)
        }
        _ => false,
    };
    if !paused {
        return Err(format!("paused recipe switch failed: {paused_response:?}"));
    }

    let state_before_viewer = (
        world.tick,
        world.checksum(),
        world.industry.clone(),
        format!(
            "{:016x}",
            world.placements.as_ref().expect("placements").checksum()
        ),
    );
    world.set_role(ClientRole::Viewer);
    let denied = world.apply(&set_recipe(workshop_id, "clothing"));
    world.set_role(ClientRole::Mayor);
    let unauthorized = rejection_code(&denied) == Some(crate::world::codes::FORBIDDEN)
        && (
            world.tick,
            world.checksum(),
            world.industry.clone(),
            format!(
                "{:016x}",
                world.placements.as_ref().expect("placements").checksum()
            ),
        ) == state_before_viewer;
    if !unauthorized {
        return Err(format!(
            "unauthorized recipe switch was not refused: {denied:?}"
        ));
    }

    world.set_content_read_only(true);
    let state_before_readonly = (
        world.tick,
        world.checksum(),
        world.industry.clone(),
        format!(
            "{:016x}",
            world.placements.as_ref().expect("placements").checksum()
        ),
    );
    let read_only = world.apply(&set_recipe(workshop_id, "clothing"));
    let readonly = rejection_code(&read_only) == Some(crate::protocol::codes::CONTENT_READ_ONLY)
        && (
            world.tick,
            world.checksum(),
            world.industry.clone(),
            format!(
                "{:016x}",
                world.placements.as_ref().expect("placements").checksum()
            ),
        ) == state_before_readonly;
    world.set_content_read_only(false);
    if !readonly {
        return Err(format!(
            "content-read-only recipe switch was not refused: {read_only:?}"
        ));
    }

    let save_path = save_dir.path().join("world.json");
    world
        .save_to(&save_path)
        .map_err(|error| format!("save: {error}"))?;
    let save_json =
        std::fs::read_to_string(&save_path).map_err(|error| format!("read save: {error}"))?;
    let save = save_path.is_file()
        && save_json.contains("\"industry\"")
        && save_json.contains("\"recipe\": \"planks\"")
        && world
            .industry
            .as_ref()
            .and_then(|store| store.site(workshop_id))
            .and_then(|site| site.recipe())
            == Some(core_city::Recipe::PLANKS);
    if !save {
        return Err("the save did not carry the switched workshop recipe".to_string());
    }

    let loaded = ServerWorld::load_from(&save_path).map_err(|error| format!("load: {error}"))?;
    let loaded_world = loaded.world;
    let reload = loaded_world.checksum() == world.checksum()
        && loaded_world.industry == world.industry
        && loaded_world
            .industry
            .as_ref()
            .and_then(|store| store.site(workshop_id))
            .and_then(|site| site.recipe())
            == Some(core_city::Recipe::PLANKS)
        && loaded_world.tick == world.tick
        && loaded_world.paused == world.paused;
    if !reload {
        return Err("the reloaded world does not match the recipe save".to_string());
    }

    Ok(RecipeSmokeReport {
        placed,
        updated,
        idempotent,
        refused,
        paused,
        unauthorized,
        readonly,
        save,
        reload,
        checksum: loaded_world.checksum(),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn recipe_fixture_is_deterministic_and_loadable() {
        let first_dir = TempDir::new("fixture-a").expect("first fixture dir");
        let second_dir = TempDir::new("fixture-b").expect("second fixture dir");
        let first_path = first_dir.path().join("world.json");
        let second_path = second_dir.path().join("world.json");
        let first = write_recipe_fixture(&first_path).expect("first fixture");
        let second = write_recipe_fixture(&second_path).expect("second fixture");
        assert_eq!(first, second);
        assert_eq!(first.placed, 3);
        assert_eq!(first.sites, 2);
        assert_eq!(first.workshops, 1);
        assert_eq!(first.checksum.len(), 16);
        let first_json = std::fs::read_to_string(&first_path).expect("read first save");
        let second_json = std::fs::read_to_string(&second_path).expect("read second save");
        assert_eq!(first_json, second_json);
        assert!(!first_json.contains("\"blueprint_path\": \"/"));
        assert!(first_json.contains("\"industry\""));
        assert!(first_json.contains("\"recipe\": \"planks\""));

        let loaded = ServerWorld::load_from(&first_path).expect("load fixture");
        assert_eq!(loaded.world.checksum(), first.checksum);
        assert_eq!(
            loaded.world.placements.as_ref().map(|s| s.placements.len()),
            Some(3)
        );
        let industry = loaded.world.industry.as_ref().expect("industry store");
        assert_eq!(industry.site_count(), 2);
        assert_eq!(
            industry
                .site(1)
                .and_then(core_city::industry::IndustrySite::recipe),
            Some(core_city::Recipe::PLANKS)
        );
        assert_eq!(
            industry.site(2).map(|site| site.kind),
            Some(IndustryKind::Farm)
        );
        assert!(industry.site(3).is_none());
    }

    #[test]
    fn recipe_smoke_is_deterministic() {
        let first = run_recipe_smoke().expect("first smoke");
        assert!(
            first.placed
                && first.updated
                && first.idempotent
                && first.refused
                && first.paused
                && first.unauthorized
                && first.readonly
                && first.save
                && first.reload
        );
        assert_eq!(first.checksum.len(), 16);
        assert!(first.checksum.bytes().all(|byte| byte.is_ascii_hexdigit()));
        let second = run_recipe_smoke().expect("second smoke");
        assert_eq!(first, second);
    }
}
