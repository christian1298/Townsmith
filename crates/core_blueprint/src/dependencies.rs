//! Content-aware dependency checks for `.tsbp` packages.
//!
//! The package loader is deny-all by default: a blueprint that lists any mod
//! or resource pack is rejected because there is no content registry yet.
//! Callers that know which content packs are active (for example the bridge
//! once it passes its live pack ids) can opt into a narrower check with
//! [`validate`], and callers that can also report the kind of each active id
//! can use [`validate_with`]. Read-only callers that only need to explain why a
//! package cannot activate use [`inspect`], which reports every declared id as
//! present or missing without loading or mutating anything.

use crate::metadata::Dependencies;

/// The base game namespace, always present and never reported as missing.
const BASE_ID: &str = "base";

/// The kind of content a declared dependency must resolve to.
///
/// [`Dependencies::mods`] entries require [`DependencyKind::Mod`] and
/// [`Dependencies::resource_packs`] entries require
/// [`DependencyKind::ResourcePack`] when a provider is supplied to
/// [`validate_with`].
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum DependencyKind {
    /// Gameplay content mod.
    Mod,
    /// Presentation-only resource pack.
    ResourcePack,
}

impl DependencyKind {
    /// Stable human-readable label used in diagnostics.
    #[must_use]
    pub fn as_str(self) -> &'static str {
        match self {
            Self::Mod => "mod",
            Self::ResourcePack => "resource pack",
        }
    }
}

/// Why a declared dependency could not be satisfied.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum DependencyReason {
    /// A required mod id has no matching active mod id.
    MissingMod,
    /// A required resource pack has no matching active resource pack, or there
    /// is no registry to resolve it.
    MissingResourcePack,
}

impl DependencyReason {
    /// Stable sort rank: mods before resource packs.
    fn sort_key(self) -> u8 {
        match self {
            Self::MissingMod => 0,
            Self::MissingResourcePack => 1,
        }
    }

    /// Stable human-readable label used in error messages.
    #[must_use]
    pub fn as_str(self) -> &'static str {
        match self {
            Self::MissingMod => "missing mod",
            Self::MissingResourcePack => "missing resource pack",
        }
    }
}

/// One unsatisfied dependency.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DependencyIssue {
    /// Required content id, trimmed.
    pub id: String,
    /// Why the id could not be satisfied.
    pub reason: DependencyReason,
}

/// Dependencies a package declares, normalized for display.
///
/// Built by [`declared`]: ids are trimmed, empty entries and the always-present
/// `base` namespace are dropped, and the remainder is sorted and deduplicated.
/// This never resolves anything; it is the read-only view a browser shows next
/// to a package that cannot be activated yet.
#[derive(Debug, Clone, Default, PartialEq, Eq)]
pub struct DeclaredDependencies {
    /// Required mod ids, sorted and deduplicated.
    pub mods: Vec<String>,
    /// Required resource pack ids, sorted and deduplicated.
    pub resource_packs: Vec<String>,
}

impl DeclaredDependencies {
    /// `true` when the package declares no mods and no resource packs.
    #[must_use]
    pub fn is_empty(&self) -> bool {
        self.mods.is_empty() && self.resource_packs.is_empty()
    }

    /// Total declared ids across both kinds.
    #[must_use]
    pub fn len(&self) -> usize {
        self.mods.len() + self.resource_packs.len()
    }
}

/// Normalize declared dependencies for read-only display.
///
/// The rules are the same as [`validate`]: trim, drop empty entries and `base`.
/// Unlike [`validate`], malformed ids are kept as declared so a browser can
/// show exactly what the package asks for instead of hiding it.
#[must_use]
pub fn declared(dependencies: &Dependencies) -> DeclaredDependencies {
    fn normalize_all(ids: &[String]) -> Vec<String> {
        let mut out: Vec<String> = ids
            .iter()
            .filter_map(|id| normalize(id).map(str::to_string))
            .collect();
        out.sort();
        out.dedup();
        out
    }
    DeclaredDependencies {
        mods: normalize_all(&dependencies.mods),
        resource_packs: normalize_all(&dependencies.resource_packs),
    }
}

/// One declared dependency and whether the supplied local index can satisfy it.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct DependencyStatus {
    /// Required content id, trimmed.
    pub id: String,
    /// Kind the package declares for this id.
    pub kind: DependencyKind,
    /// `true` when a matching id of the same kind is available locally.
    pub present: bool,
}

/// Read-only result of [`inspect`].
///
/// `dependencies` keeps the [`declared`] order: mods first, then resource
/// packs, each sorted by id. Both lists are already trimmed, deduplicated, and
/// free of empty entries and `base`.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct InspectionReport {
    /// Every normalized declaration, in stable display order.
    pub dependencies: Vec<DependencyStatus>,
    /// `true` when every declaration is present.
    pub resolved: bool,
    /// Missing ids in the same order as `dependencies`.
    pub missing: Vec<String>,
}

impl Default for InspectionReport {
    fn default() -> Self {
        Self {
            dependencies: Vec::new(),
            resolved: true,
            missing: Vec::new(),
        }
    }
}

impl InspectionReport {
    /// Number of declarations the supplied index satisfies.
    #[must_use]
    pub fn present_count(&self) -> usize {
        self.dependencies
            .iter()
            .filter(|status| status.present)
            .count()
    }

    /// Number of declarations the supplied index cannot satisfy.
    #[must_use]
    pub fn missing_count(&self) -> usize {
        self.missing.len()
    }
}

/// Inspect declared dependencies against the ids available locally.
///
/// This is a read-only explanation, not a load: it never opens a package,
/// reads content, resolves a registry, or mutates any state. It is the
/// counterpart of [`validate`] for a browser that must show *which* declared
/// ids are present and which are missing.
///
/// Declarations use exactly the [`declared`] normalization: ids are trimmed,
/// empty entries and the always-present `base` namespace are dropped, and the
/// remainder is sorted and deduplicated. `available_mods` and `available_packs`
/// are trimmed and filtered the same way. A declaration is `present` when it
/// uses the dependency grammar and an available id of the declared kind
/// matches it on exact string equality or namespace equality (`mymod` vs
/// `mymod:pack`; both sides split at the first `:`), the same matching rule as
/// [`validate`]. Malformed declarations stay in the report as missing so a
/// browser can show what the package asked for.
///
/// `resolved` is `true` only when every declaration is present. With no
/// `available_packs`, a mods-only package agrees with [`validate`]: inspecting
/// `available_mods` yields the same `resolved` value as validating the same
/// active ids. Resource packs can resolve here when a caller supplies
/// `available_packs`, which [`validate`] cannot do without a kind provider.
#[must_use]
pub fn inspect(
    dependencies: &Dependencies,
    available_mods: &[String],
    available_packs: &[String],
) -> InspectionReport {
    let declared = declared(dependencies);
    let mods: Vec<&str> = available_mods
        .iter()
        .filter_map(|id| normalize(id))
        .collect();
    let packs: Vec<&str> = available_packs
        .iter()
        .filter_map(|id| normalize(id))
        .collect();

    let mut statuses = Vec::with_capacity(declared.len());
    for id in declared.mods {
        statuses.push(DependencyStatus {
            present: available_contains(&mods, &id),
            id,
            kind: DependencyKind::Mod,
        });
    }
    for id in declared.resource_packs {
        statuses.push(DependencyStatus {
            present: available_contains(&packs, &id),
            id,
            kind: DependencyKind::ResourcePack,
        });
    }

    let resolved = statuses.iter().all(|status| status.present);
    let missing = statuses
        .iter()
        .filter(|status| !status.present)
        .map(|status| status.id.clone())
        .collect();
    InspectionReport {
        dependencies: statuses,
        resolved,
        missing,
    }
}

/// Whether one normalized declaration matches an available id of its kind.
fn available_contains(available: &[&str], required: &str) -> bool {
    is_valid_dependency_id(required) && available.iter().any(|id| matches_id(id, required))
}

/// Validate the declared dependencies against the active content ids.
///
/// Active IDs are trimmed; empty entries and `base` are ignored. A required
/// mod matches an active id on exact string equality or on namespace equality
/// (`mymod` vs `mymod:pack`; both sides are split at the first `:`). Required
/// mods are trimmed, deduplicated, and empty and `base` entries are dropped.
/// Non-empty `resource_packs` always produce
/// [`DependencyReason::MissingResourcePack`] because the runtime has no
/// resource-pack registry yet.
///
/// Malformed ids are rejected before matching and reported as missing for
/// their declared kind. A namespaced id must match
/// `^[a-z0-9_]+:[a-z0-9_./-]+$`; a bare id must match `^[a-z0-9_]+$`.
///
/// Issues are sorted by `(id, reason)` with mods before resource packs for the
/// same id. Returns `Ok(())` when the dependency list is satisfied.
///
/// # Errors
///
/// Returns every unsatisfied dependency, sorted deterministically. The list is
/// never empty on failure.
pub fn validate(
    dependencies: &Dependencies,
    active_ids: &[&str],
) -> Result<(), Vec<DependencyIssue>> {
    validate_with(dependencies, active_ids, None)
}

/// Validate the declared dependencies with an optional kind provider.
///
/// Matching is identical to [`validate`]: active IDs are trimmed; empty
/// entries and `base` are ignored; a required id matches an active id on exact
/// string equality or on namespace equality (`mymod` vs `mymod:pack`; both
/// sides are split at the first `:`).
///
/// `provider` only decides the **kind** of an already-matching active id. It
/// is called as `provider(active_id, required_kind)` for every normalized
/// active id that matches the requirement, and the requirement is satisfied
/// when any such call returns `true`. The provider never adds ids, so an id
/// that is absent from `active_ids` still fails. It is not called for empty,
/// `base`, or unmatched entries.
///
/// - `None` keeps the previous behavior exactly: required mods need an active
///   id, and any non-empty `resource_packs` entry fails with
///   [`DependencyReason::MissingResourcePack`] because there is no
///   resource-pack registry.
/// - `Some(provider)` requires a matching active id to be reported as
///   [`DependencyKind::Mod`] for a declared mod and as
///   [`DependencyKind::ResourcePack`] for a declared resource pack. A kind
///   mismatch is reported as [`DependencyReason::MissingMod`] for a declared
///   mod and as [`DependencyReason::MissingResourcePack`] for a declared
///   resource pack, so the issue reason still names the declaration that
///   failed.
///
/// Malformed ids are rejected before matching and reported as missing for
/// their declared kind. A namespaced id must match
/// `^[a-z0-9_]+:[a-z0-9_./-]+$`; a bare id must match `^[a-z0-9_]+$`.
///
/// Issues are sorted by `(id, reason)` with mods before resource packs for the
/// same id. Returns `Ok(())` when the dependency list is satisfied.
///
/// # Errors
///
/// Returns every unsatisfied dependency, sorted deterministically. The list is
/// never empty on failure.
#[allow(clippy::type_complexity)]
pub fn validate_with(
    dependencies: &Dependencies,
    active_ids: &[&str],
    provider: Option<&dyn Fn(&str, DependencyKind) -> bool>,
) -> Result<(), Vec<DependencyIssue>> {
    let active: Vec<&str> = active_ids.iter().filter_map(|id| normalize(id)).collect();
    let mut issues = Vec::new();

    for required in &dependencies.mods {
        let Some(required) = normalize(required) else {
            continue;
        };
        if !is_valid_dependency_id(required)
            || !satisfied(&active, required, DependencyKind::Mod, provider)
        {
            issues.push(DependencyIssue {
                id: required.to_string(),
                reason: DependencyReason::MissingMod,
            });
        }
    }

    for required in &dependencies.resource_packs {
        let Some(required) = normalize(required) else {
            continue;
        };
        if !is_valid_dependency_id(required)
            || !satisfied(&active, required, DependencyKind::ResourcePack, provider)
        {
            issues.push(DependencyIssue {
                id: required.to_string(),
                reason: DependencyReason::MissingResourcePack,
            });
        }
    }

    if issues.is_empty() {
        return Ok(());
    }

    issues.sort_by(|left, right| {
        left.id
            .cmp(&right.id)
            .then_with(|| left.reason.sort_key().cmp(&right.reason.sort_key()))
    });
    issues.dedup();
    Err(issues)
}

/// Whether one required id is satisfied by `active`.
///
/// Without a provider, only mods can be satisfied, by an exact or namespace
/// match. With a provider, a matching active id must also report `kind`.
#[allow(clippy::type_complexity)]
fn satisfied(
    active: &[&str],
    required: &str,
    kind: DependencyKind,
    provider: Option<&dyn Fn(&str, DependencyKind) -> bool>,
) -> bool {
    active.iter().any(|active| {
        if !matches_id(active, required) {
            return false;
        }
        match provider {
            None => kind == DependencyKind::Mod,
            Some(provider) => provider(active, kind),
        }
    })
}

/// Exact id equality or namespace equality (`mymod` vs `mymod:pack`).
pub(crate) fn matches_id(active: &str, required: &str) -> bool {
    active == required || namespace(active) == namespace(required)
}

/// Trim an id, dropping empty entries and the always-present `base` namespace.
fn normalize(id: &str) -> Option<&str> {
    let trimmed = id.trim();
    if trimmed.is_empty() || trimmed == BASE_ID {
        None
    } else {
        Some(trimmed)
    }
}

/// Namespace of an id, split at the first `:`.
pub(crate) fn namespace(id: &str) -> &str {
    id.split_once(':').map_or(id, |(namespace, _)| namespace)
}

/// Whether `id` uses the documented dependency grammar.
///
/// Namespaced ids (`namespace:path`) use the content-id grammar
/// `^[a-z0-9_]+:[a-z0-9_./-]+$`. Bare ids use the mod-id grammar
/// `^[a-z0-9_]+$` (the namespace part of
/// `^[a-z0-9_]+(:[a-z0-9_]+)?$`). [`normalize`] has already trimmed the id and
/// dropped empty entries and `base`.
fn is_valid_dependency_id(id: &str) -> bool {
    match id.split_once(':') {
        Some((namespace, path)) => {
            !namespace.is_empty()
                && !path.is_empty()
                && !path.contains(':')
                && namespace.bytes().all(is_namespace_byte)
                && path.bytes().all(is_content_path_byte)
        }
        None => !id.is_empty() && id.bytes().all(is_namespace_byte),
    }
}

fn is_namespace_byte(byte: u8) -> bool {
    byte.is_ascii_lowercase() || byte.is_ascii_digit() || byte == b'_'
}

fn is_content_path_byte(byte: u8) -> bool {
    is_namespace_byte(byte) || matches!(byte, b'.' | b'/' | b'-')
}

#[cfg(test)]
mod tests {
    use super::{
        inspect, validate, validate_with, DependencyIssue, DependencyKind, DependencyReason,
        DependencyStatus, InspectionReport,
    };
    use crate::metadata::Dependencies;

    fn dependencies(mods: &[&str], resource_packs: &[&str]) -> Dependencies {
        Dependencies {
            mods: mods.iter().map(|id| (*id).to_string()).collect(),
            resource_packs: resource_packs.iter().map(|id| (*id).to_string()).collect(),
            ..Dependencies::default()
        }
    }

    fn ids(ids: &[&str]) -> Vec<String> {
        ids.iter().map(|id| (*id).to_string()).collect()
    }

    fn status(id: &str, kind: DependencyKind, present: bool) -> DependencyStatus {
        DependencyStatus {
            id: id.to_string(),
            kind,
            present,
        }
    }

    fn report(
        dependencies: &[DependencyStatus],
        resolved: bool,
        missing: &[&str],
    ) -> InspectionReport {
        InspectionReport {
            dependencies: dependencies.to_vec(),
            resolved,
            missing: ids(missing),
        }
    }

    fn issue(id: &str, reason: DependencyReason) -> DependencyIssue {
        DependencyIssue {
            id: id.to_string(),
            reason,
        }
    }

    #[test]
    fn empty_dependencies_validate() {
        assert_eq!(validate(&Dependencies::default(), &[]), Ok(()));
        assert_eq!(
            validate(&Dependencies::default(), &["mymod", "base"]),
            Ok(())
        );
    }

    #[test]
    fn exact_active_id_matches() {
        let deps = dependencies(&["mymod"], &[]);
        assert_eq!(validate(&deps, &["mymod"]), Ok(()));
    }

    #[test]
    fn bare_requirement_matches_namespaced_active_id() {
        let deps = dependencies(&["mymod"], &[]);
        assert_eq!(validate(&deps, &["mymod:furniture"]), Ok(()));
    }

    #[test]
    fn namespaced_requirement_matches_bare_active_id() {
        let deps = dependencies(&["mymod:furniture"], &[]);
        assert_eq!(validate(&deps, &["mymod"]), Ok(()));
    }

    #[test]
    fn malformed_mod_ids_are_rejected_before_matching() {
        for id in [
            "Foo:bar",
            "mymod:Path",
            "mymod:path:extra",
            "Mymod",
            "mymod-pack",
            "mymod path",
        ] {
            assert_eq!(
                validate(&dependencies(&[id], &[]), &[id]),
                Err(vec![issue(id, DependencyReason::MissingMod)]),
                "{id:?} must be rejected even when an active id matches it"
            );
        }
    }

    #[test]
    fn malformed_resource_pack_ids_keep_the_declared_reason() {
        assert_eq!(
            validate(&dependencies(&[], &["Terrain-pack"]), &["Terrain-pack"]),
            Err(vec![issue(
                "Terrain-pack",
                DependencyReason::MissingResourcePack
            )])
        );
    }

    #[test]
    fn documented_dependency_id_grammar_is_accepted() {
        let mods = dependencies(&["mymod", "mod_1:path/to-item.v2"], &[]);
        assert_eq!(validate(&mods, &["mymod", "mod_1:path/to-item.v2"]), Ok(()));

        let packs = dependencies(&[], &["terrain_pack", "packs:ui/clean-2"]);
        let provider = |_: &str, kind: DependencyKind| kind == DependencyKind::ResourcePack;
        assert_eq!(
            validate_with(
                &packs,
                &["terrain_pack", "packs:ui/clean-2"],
                Some(&provider)
            ),
            Ok(())
        );
    }

    #[test]
    fn mismatched_mod_is_reported() {
        let deps = dependencies(&["mymod"], &[]);
        assert_eq!(
            validate(&deps, &["othermod"]),
            Err(vec![issue("mymod", DependencyReason::MissingMod)])
        );
        assert_eq!(
            validate(&deps, &["mymod2:furniture"]),
            Err(vec![issue("mymod", DependencyReason::MissingMod)])
        );
    }

    #[test]
    fn base_is_always_available() {
        assert_eq!(
            validate(&dependencies(&["base"], &[]), &[]),
            Ok(()),
            "a base-only requirement is always satisfied"
        );
        assert_eq!(validate(&dependencies(&[], &[]), &["base"]), Ok(()));
    }

    #[test]
    fn duplicates_and_blanks_collapse() {
        let deps = dependencies(&[" mymod ", "mymod", "", "   ", "base"], &["", "  "]);
        assert_eq!(
            validate(&deps, &[]),
            Err(vec![issue("mymod", DependencyReason::MissingMod)])
        );
    }

    #[test]
    fn issues_are_sorted_by_id_then_reason() {
        let deps = dependencies(&["zeta", "alpha", "same", ""], &["beta", "same"]);
        assert_eq!(
            validate(&deps, &[]),
            Err(vec![
                issue("alpha", DependencyReason::MissingMod),
                issue("beta", DependencyReason::MissingResourcePack),
                issue("same", DependencyReason::MissingMod),
                issue("same", DependencyReason::MissingResourcePack),
                issue("zeta", DependencyReason::MissingMod),
            ])
        );
    }

    #[test]
    fn resource_packs_fail_closed_even_when_active() {
        let deps = dependencies(&[], &["terrain_pack"]);
        assert_eq!(
            validate(&deps, &["terrain_pack"]),
            Err(vec![issue(
                "terrain_pack",
                DependencyReason::MissingResourcePack
            )])
        );
    }

    #[test]
    fn active_ids_are_trimmed() {
        let deps = dependencies(&["mymod"], &[]);
        assert_eq!(validate(&deps, &[" mymod "]), Ok(()));
    }

    #[test]
    fn dependency_kind_labels_are_stable() {
        assert_eq!(DependencyKind::Mod.as_str(), "mod");
        assert_eq!(DependencyKind::ResourcePack.as_str(), "resource pack");
    }

    #[test]
    fn provider_kind_match_satisfies_mod() {
        let deps = dependencies(&["mymod"], &[]);
        let provider = |_: &str, kind: DependencyKind| kind == DependencyKind::Mod;
        assert_eq!(validate_with(&deps, &["mymod"], Some(&provider)), Ok(()));
    }

    #[test]
    fn provider_mod_declared_as_resource_pack_is_missing() {
        let deps = dependencies(&["mymod"], &[]);
        let provider = |_: &str, kind: DependencyKind| kind == DependencyKind::ResourcePack;
        assert_eq!(
            validate_with(&deps, &["mymod"], Some(&provider)),
            Err(vec![issue("mymod", DependencyReason::MissingMod)])
        );
    }

    #[test]
    fn provider_kind_match_satisfies_resource_pack() {
        let deps = dependencies(&[], &["terrain_pack"]);
        let provider = |_: &str, kind: DependencyKind| kind == DependencyKind::ResourcePack;
        assert_eq!(
            validate_with(&deps, &["terrain_pack"], Some(&provider)),
            Ok(())
        );
    }

    #[test]
    fn provider_resource_pack_declared_as_mod_is_missing() {
        let deps = dependencies(&[], &["terrain_pack"]);
        let provider = |_: &str, kind: DependencyKind| kind == DependencyKind::Mod;
        assert_eq!(
            validate_with(&deps, &["terrain_pack"], Some(&provider)),
            Err(vec![issue(
                "terrain_pack",
                DependencyReason::MissingResourcePack
            )])
        );
    }

    #[test]
    fn provider_kind_selects_between_same_id() {
        let deps = dependencies(&["shared"], &["shared"]);
        let mods = |_: &str, kind: DependencyKind| kind == DependencyKind::Mod;
        assert_eq!(
            validate_with(&deps, &["shared"], Some(&mods)),
            Err(vec![issue("shared", DependencyReason::MissingResourcePack)])
        );
        let packs = |_: &str, kind: DependencyKind| kind == DependencyKind::ResourcePack;
        assert_eq!(
            validate_with(&deps, &["shared"], Some(&packs)),
            Err(vec![issue("shared", DependencyReason::MissingMod)])
        );
    }

    #[test]
    fn provider_absent_keeps_existing_behavior() {
        let deps = dependencies(&["mymod"], &["terrain_pack"]);
        let active = ["mymod", "terrain_pack"];
        assert_eq!(
            validate(&deps, &active),
            validate_with(&deps, &active, None)
        );
        assert_eq!(
            validate_with(&deps, &active, None),
            Err(vec![issue(
                "terrain_pack",
                DependencyReason::MissingResourcePack
            )])
        );
    }

    #[test]
    fn provider_preserves_namespace_and_exact_matching() {
        let mods = |_: &str, kind: DependencyKind| kind == DependencyKind::Mod;
        assert_eq!(
            validate_with(
                &dependencies(&["mymod"], &[]),
                &["mymod:furniture"],
                Some(&mods)
            ),
            Ok(()),
            "bare requirement matches a namespaced active mod"
        );
        assert_eq!(
            validate_with(
                &dependencies(&["mymod:furniture"], &[]),
                &["mymod"],
                Some(&mods)
            ),
            Ok(()),
            "namespaced requirement matches a bare active mod"
        );
        assert_eq!(
            validate_with(
                &dependencies(&["mymod"], &[]),
                &["othermod:furniture"],
                Some(&mods)
            ),
            Err(vec![issue("mymod", DependencyReason::MissingMod)])
        );

        let packs = |_: &str, kind: DependencyKind| kind == DependencyKind::ResourcePack;
        assert_eq!(
            validate_with(
                &dependencies(&[], &["terrain"]),
                &["terrain:hires"],
                Some(&packs)
            ),
            Ok(())
        );
        assert_eq!(
            validate_with(
                &dependencies(&[], &["terrain:hires"]),
                &["terrain"],
                Some(&packs)
            ),
            Ok(())
        );
    }

    #[test]
    fn provider_does_not_add_missing_ids() {
        let deps = dependencies(&["mymod"], &["terrain_pack"]);
        let provider = |_: &str, _: DependencyKind| true;
        assert_eq!(
            validate_with(&deps, &[], Some(&provider)),
            Err(vec![
                issue("mymod", DependencyReason::MissingMod),
                issue("terrain_pack", DependencyReason::MissingResourcePack),
            ])
        );
    }

    #[test]
    fn provider_sees_normalized_active_ids() {
        let deps = dependencies(&["mymod"], &[]);
        let provider =
            |id: &str, kind: DependencyKind| id == "mymod" && kind == DependencyKind::Mod;
        assert_eq!(validate_with(&deps, &[" mymod "], Some(&provider)), Ok(()));
    }

    #[test]
    fn provider_ignores_base_and_blank_requirements() {
        let deps = dependencies(&["", "  ", "base"], &["base", ""]);
        let provider = |_: &str, _: DependencyKind| panic!("provider should not be consulted");
        assert_eq!(validate_with(&deps, &[], Some(&provider)), Ok(()));
    }

    #[test]
    fn inspect_reports_all_present() {
        let deps = dependencies(&["mymod"], &["terrain_pack"]);
        assert_eq!(
            inspect(&deps, &ids(&["mymod"]), &ids(&["terrain_pack"]),),
            report(
                &[
                    status("mymod", DependencyKind::Mod, true),
                    status("terrain_pack", DependencyKind::ResourcePack, true),
                ],
                true,
                &[],
            )
        );
    }

    #[test]
    fn inspect_reports_one_missing_mod() {
        let deps = dependencies(&["mymod"], &[]);
        assert_eq!(
            inspect(&deps, &[], &[]),
            report(
                &[status("mymod", DependencyKind::Mod, false)],
                false,
                &["mymod"],
            )
        );
    }

    #[test]
    fn inspect_reports_one_missing_pack() {
        let deps = dependencies(&[], &["terrain_pack"]);
        assert_eq!(
            inspect(&deps, &[], &[]),
            report(
                &[status("terrain_pack", DependencyKind::ResourcePack, false)],
                false,
                &["terrain_pack"],
            )
        );
    }

    #[test]
    fn inspect_reports_mixed_presence() {
        let deps = dependencies(&["present_mod", "missing_mod"], &["present_pack"]);
        assert_eq!(
            inspect(&deps, &ids(&["present_mod"]), &ids(&["present_pack"]),),
            report(
                &[
                    status("missing_mod", DependencyKind::Mod, false),
                    status("present_mod", DependencyKind::Mod, true),
                    status("present_pack", DependencyKind::ResourcePack, true),
                ],
                false,
                &["missing_mod"],
            )
        );
    }

    #[test]
    fn inspect_uses_namespace_matching_like_validate() {
        let deps = dependencies(&["mymod"], &[]);
        assert!(inspect(&deps, &ids(&["mymod:furniture"]), &[]).resolved);
        let deps = dependencies(&["mymod:furniture"], &[]);
        assert!(inspect(&deps, &ids(&["mymod"]), &[]).resolved);
        let packs = dependencies(&[], &["terrain"]);
        assert!(inspect(&packs, &[], &ids(&["terrain:hires"])).resolved);
    }

    #[test]
    fn inspect_ignores_blank_and_base_ids() {
        let deps = dependencies(&["", "  ", "base", " mymod "], &["base", "", "  "]);
        assert_eq!(
            inspect(&deps, &ids(&["mymod"]), &[]),
            report(&[status("mymod", DependencyKind::Mod, true)], true, &[],),
            "blank and base declarations are dropped, available ids are trimmed"
        );
        assert_eq!(
            inspect(
                &dependencies(&[], &[]),
                &ids(&["", "base"]),
                &ids(&["base"])
            ),
            InspectionReport::default()
        );
    }

    #[test]
    fn inspect_deduplicates_and_keeps_declared_order() {
        let deps = dependencies(
            &["zeta", "alpha", "alpha", " mymod ", "mymod"],
            &["beta", "alpha", "alpha"],
        );
        let report = inspect(&deps, &ids(&["alpha"]), &ids(&["alpha", "beta"]));
        assert_eq!(
            report.dependencies,
            vec![
                status("alpha", DependencyKind::Mod, true),
                status("mymod", DependencyKind::Mod, false),
                status("zeta", DependencyKind::Mod, false),
                status("alpha", DependencyKind::ResourcePack, true),
                status("beta", DependencyKind::ResourcePack, true),
            ],
            "mods stay before resource packs, each list sorted by id"
        );
        assert_eq!(report.missing, ids(&["mymod", "zeta"]));
        assert_eq!(report.present_count(), 3);
        assert_eq!(report.missing_count(), 2);
    }

    #[test]
    fn inspect_treats_malformed_ids_as_missing() {
        let deps = dependencies(&["Foo:bar"], &["Terrain-pack"]);
        let report = inspect(&deps, &ids(&["Foo:bar"]), &ids(&["Terrain-pack"]));
        assert!(!report.resolved);
        assert_eq!(
            report.missing,
            ids(&["Foo:bar", "Terrain-pack"]),
            "matching available ids do not make malformed declarations valid"
        );
        assert!(report.dependencies.iter().all(|status| !status.present));
    }

    #[test]
    fn inspect_resolved_agrees_with_validate_for_mods() {
        let deps = dependencies(&["mymod", "other"], &[]);
        for active in [
            vec![],
            ids(&["mymod"]),
            ids(&["mymod:furniture"]),
            ids(&["mymod", "other"]),
        ] {
            let active_refs: Vec<&str> = active.iter().map(String::as_str).collect();
            assert_eq!(
                inspect(&deps, &active, &[]).resolved,
                validate(&deps, &active_refs).is_ok(),
                "inspection and validation disagree for {active:?}"
            );
        }
    }

    #[test]
    fn inspect_resolves_packs_that_validate_cannot() {
        let deps = dependencies(&[], &["terrain_pack"]);
        assert_eq!(
            validate(&deps, &["terrain_pack"]),
            Err(vec![issue(
                "terrain_pack",
                DependencyReason::MissingResourcePack
            )]),
            "legacy validation has no resource-pack registry"
        );
        assert!(inspect(&deps, &[], &ids(&["terrain_pack"])).resolved);
        let provider = |_: &str, kind: DependencyKind| kind == DependencyKind::ResourcePack;
        assert_eq!(
            validate_with(&deps, &["terrain_pack"], Some(&provider)),
            Ok(()),
            "kind-aware validation agrees with inspection when the pack is available"
        );
    }
}
