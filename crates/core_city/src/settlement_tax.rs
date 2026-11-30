//! Settlement tax resolution (D-039 option A) with settlement attribution.
//!
//! [`crate::tax_composition`] composes a settlement rate with a district
//! multiplier when the caller already knows which rate applies. This module
//! answers that previous question: given home and workplace sites, which
//! settlement owns each site, and what does the rate do there?
//!
//! Each site resolves independently:
//!
//! ```text
//! combined_i = min(8.0, multiplier_i * (1 + rate_i / 100))
//! ```
//!
//! `rate_i` is the [`Settlement::tax_rate`](crate::Settlement::tax_rate) of the
//! settlement returned by [`SettlementStore::owner_at`], or `0` for a neutral
//! location. Attribution deliberately reuses `owner_at`: nearest containing
//! centre, lower id on an exact tie. It does not use the district-policy
//! smallest-id rule.
//!
//! # Weighting
//!
//! A home site is weighted by its residents and a workplace site by its staff.
//! Rows aggregate the sites of one kind and one settlement; the row's factors
//! are the weight-weighted means of the per-site values:
//!
//! ```text
//! base_multiplier_i     = multiplier_i
//! combined_multiplier_i = min(8.0, multiplier_i * (1 + rate_i / 100))
//! row.base              = sum(weight_i * base_i) / sum(weight_i)
//! row.combined          = sum(weight_i * combined_i) / sum(weight_i)
//! ```
//!
//! Home and workplace totals are kept separate because resident and business
//! tax bases are separate; the module never averages the two kinds together.
//! This is the per-location-then-weight order from
//! [[81 - Settlement Tax Composition]] §4; a mean of separate means is wrong.
//!
//! # Neutral cases
//!
//! The neutral factor is `1.0`. A missing store, a store from another world
//! seed, a site outside every settlement, and a site owned by an unowned
//! settlement all resolve to a row with `settlement: None`, `rate: 0`, and
//! `combined_multiplier == base_multiplier`. An owned settlement with rate `0`
//! is still attributed and keeps its id in the row; only the surcharge is zero.
//! Sites with weight `0` are validated but contribute no row and no weight.
//!
//! # Determinism
//!
//! Per-site values are computed once, then sorted by kind, settlement id, rate,
//! multiplier bits, weight, and coordinates before any `f64` accumulation. The
//! same multiset of sites therefore returns bit-identical rows and totals
//! regardless of input order. There is no intermediate integer rounding; a
//! treasury consumer floors the final amount once.
//!
//! # Status
//!
//! D-039 remains **Proposed** and Q-121/Q-122 are open. This module reads the
//! settlement store but is not wired into the economy tick, the server, a
//! bridge payload, or a save. Nothing here is serialized.

use std::error::Error;
use std::fmt;

use crate::settlement::{SettlementStore, MAX_SETTLEMENT_TAX_RATE};
use crate::tax_composition::{TaxCompositionError, TaxLocation, TAX_COMPOSITION_CAP};

/// Largest combined tax multiplier for one site.
///
/// This is the same per-location cap used by [`crate::tax_composition`]: the
/// district maximum `4.0` times a 100% settlement surcharge `2.0`.
pub const SETTLEMENT_TAX_CAP: f64 = TAX_COMPOSITION_CAP;

/// Whether a site carries residents or staff.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum SettlementTaxKind {
    /// A home site, weighted by residents.
    Home,
    /// A workplace site, weighted by staff.
    Workplace,
}

/// One home or workplace used to resolve settlement tax.
///
/// `multiplier` is the D-030 district multiplier at the site. `weight` is the
/// resident count for [`SettlementTaxKind::Home`] and the staff count for
/// [`SettlementTaxKind::Workplace`]. Construct with [`SettlementTaxSite::home`]
/// or [`SettlementTaxSite::workplace`], or fill the public fields directly;
/// validation happens when [`resolve_settlement_tax`] runs.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct SettlementTaxSite {
    /// Home or workplace.
    pub kind: SettlementTaxKind,
    /// World `x` in metres.
    pub x: i32,
    /// World `z` in metres.
    pub z: i32,
    /// District tax multiplier at this site.
    pub multiplier: f64,
    /// Residents for a home, staff for a workplace.
    pub weight: u64,
}

impl SettlementTaxSite {
    /// A home site weighted by residents.
    #[must_use]
    pub const fn home(x: i32, z: i32, multiplier: f64, residents: u64) -> Self {
        Self {
            kind: SettlementTaxKind::Home,
            x,
            z,
            multiplier,
            weight: residents,
        }
    }

    /// A workplace site weighted by staff.
    #[must_use]
    pub const fn workplace(x: i32, z: i32, multiplier: f64, staff: u64) -> Self {
        Self {
            kind: SettlementTaxKind::Workplace,
            x,
            z,
            multiplier,
            weight: staff,
        }
    }
}

/// Resolved settlement tax for one kind and one settlement.
///
/// Rows are ordered by kind (home first), then by settlement id, with the
/// neutral [`None`] bucket first. A zero-weight row is never emitted.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct SettlementTaxRow {
    /// Home or workplace.
    pub kind: SettlementTaxKind,
    /// Owning settlement id, or `None` for the neutral bucket.
    pub settlement: Option<u64>,
    /// Settlement rate in percent; `0` for the neutral bucket.
    pub rate: u16,
    /// Total residents or staff in this row.
    pub weight: u64,
    /// Weight-weighted mean district multiplier.
    pub base_multiplier: f64,
    /// Weight-weighted mean of `min(8.0, multiplier * (1 + rate / 100))`.
    pub combined_multiplier: f64,
}

/// Weighted totals for one kind.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct SettlementTaxKindTotal {
    /// Total residents or staff across every row of this kind.
    pub weight: u64,
    /// Weight-weighted mean district multiplier; `1.0` when the weight is zero.
    pub base_multiplier: f64,
    /// Weight-weighted mean combined multiplier; `1.0` when the weight is zero.
    pub combined_multiplier: f64,
}

/// A full settlement tax resolution for a set of sites.
#[derive(Debug, Clone, PartialEq)]
pub struct SettlementTaxResolution {
    /// Per-settlement rows in the documented stable order.
    pub rows: Vec<SettlementTaxRow>,
    /// Resident-weighted totals.
    pub home: SettlementTaxKindTotal,
    /// Staff-weighted totals.
    pub workplace: SettlementTaxKindTotal,
}

impl SettlementTaxResolution {
    /// Totals for one kind.
    #[must_use]
    pub const fn total(&self, kind: SettlementTaxKind) -> SettlementTaxKindTotal {
        match kind {
            SettlementTaxKind::Home => self.home,
            SettlementTaxKind::Workplace => self.workplace,
        }
    }

    /// Rows of one kind in stable order.
    pub fn rows_for(&self, kind: SettlementTaxKind) -> impl Iterator<Item = &SettlementTaxRow> {
        self.rows.iter().filter(move |row| row.kind == kind)
    }
}

/// Errors from resolving settlement tax.
#[derive(Debug, Clone, Copy, PartialEq)]
pub enum SettlementTaxError {
    /// A settlement tax rate was above 100 percent.
    InvalidRate {
        /// Rejected rate.
        rate: u16,
    },
    /// A site multiplier was not finite or was negative.
    InvalidMultiplier {
        /// Rejected multiplier.
        multiplier: f64,
    },
    /// Weight or weighted-sum accumulation produced a non-finite result.
    NonFiniteResult,
    /// The total weight for one row or kind does not fit `u64`.
    WeightOverflow,
}

impl SettlementTaxError {
    /// Stable machine-readable code.
    #[must_use]
    pub const fn code(self) -> &'static str {
        match self {
            Self::InvalidRate { .. } => "settlement.tax.invalid_rate",
            Self::InvalidMultiplier { .. } => "settlement.tax.invalid_multiplier",
            Self::NonFiniteResult => "settlement.tax.non_finite_result",
            Self::WeightOverflow => "settlement.tax.weight_overflow",
        }
    }
}

impl fmt::Display for SettlementTaxError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::InvalidRate { rate } => write!(
                f,
                "settlement tax rate {rate}% is above {MAX_SETTLEMENT_TAX_RATE}%"
            ),
            Self::InvalidMultiplier { multiplier } => write!(
                f,
                "settlement tax multiplier {multiplier} must be finite and non-negative"
            ),
            Self::NonFiniteResult => f.write_str("settlement tax result is not finite"),
            Self::WeightOverflow => f.write_str("settlement tax weight total overflows u64"),
        }
    }
}

impl Error for SettlementTaxError {}

/// Resolve settlement tax for home and workplace sites.
///
/// Each site is attributed with [`SettlementStore::owner_at`] and resolved with
/// `min(8.0, multiplier * (1 + rate / 100))`, where `rate` is the owning
/// settlement's `tax_rate` in percent. Rows aggregate by kind and settlement,
/// weighted by residents for homes and staff for workplaces.
///
/// A missing store, or a store whose `seed` differs from `world_seed`, makes
/// every site neutral. A missing store is represented by `None`. Passing the
/// world seed explicitly keeps a foreign save from contributing tax.
///
/// # Errors
///
/// Returns [`SettlementTaxError::InvalidMultiplier`] for a non-finite or
/// negative site multiplier, [`SettlementTaxError::InvalidRate`] for an owning
/// settlement rate above 100, [`SettlementTaxError::WeightOverflow`] if one row
/// or kind exceeds `u64` total weight, and
/// [`SettlementTaxError::NonFiniteResult`] if weighted accumulation overflows
/// `f64`. Invalid input is rejected even when the site weight is zero.
///
/// # Examples
///
/// ```
/// use core_city::{resolve_settlement_tax, SettlementTaxSite};
///
/// let sites = [
///     SettlementTaxSite::home(0, 0, 1.5, 100),
///     SettlementTaxSite::workplace(0, 0, 2.0, 25),
/// ];
/// let resolution =
///     resolve_settlement_tax(None, 2026, &sites).expect("neutral resolution");
///
/// assert_eq!(resolution.home.weight, 100);
/// assert_eq!(resolution.home.combined_multiplier, 1.5);
/// assert_eq!(resolution.workplace.weight, 25);
/// assert_eq!(resolution.workplace.combined_multiplier, 2.0);
/// ```
pub fn resolve_settlement_tax(
    store: Option<&SettlementStore>,
    world_seed: u64,
    sites: &[SettlementTaxSite],
) -> Result<SettlementTaxResolution, SettlementTaxError> {
    // A store from another world is not evidence for this one.
    let store = store.filter(|store| store.seed == world_seed);

    let mut contributions = Vec::with_capacity(sites.len());
    for site in sites {
        let owner = store
            .and_then(|store| store.owner_at(site.x, site.z))
            .filter(|settlement| settlement.is_owned());
        let rate = owner.map_or(0, |settlement| settlement.tax_rate);
        // Validate every site, including a zero-weight one, so bad input is
        // never silently dropped.
        let location = TaxLocation::new(site.multiplier, rate).map_err(map_error)?;
        if site.weight == 0 {
            continue;
        }
        contributions.push(Contribution {
            kind: site.kind,
            settlement: owner.map(|settlement| settlement.id),
            rate,
            weight: site.weight,
            base: location.multiplier(),
            combined: location.combined_multiplier(),
            x: site.x,
            z: site.z,
        });
    }

    // Canonical order before any float accumulation. Positive finite floats
    // order by bit pattern, so this is also ascending multiplier order.
    contributions.sort_unstable_by(|a, b| {
        (
            a.kind,
            a.settlement,
            a.rate,
            a.base.to_bits(),
            a.weight,
            a.x,
            a.z,
        )
            .cmp(&(
                b.kind,
                b.settlement,
                b.rate,
                b.base.to_bits(),
                b.weight,
                b.x,
                b.z,
            ))
    });

    let mut rows = Vec::new();
    let mut start = 0;
    while start < contributions.len() {
        let kind = contributions[start].kind;
        let settlement = contributions[start].settlement;
        let rate = contributions[start].rate;
        let mut acc = Accumulator::default();
        let mut end = start;
        while end < contributions.len()
            && contributions[end].kind == kind
            && contributions[end].settlement == settlement
        {
            acc.push(&contributions[end])?;
            end += 1;
        }
        let (weight, base_multiplier, combined_multiplier) = acc.finish()?;
        rows.push(SettlementTaxRow {
            kind,
            settlement,
            rate,
            weight,
            base_multiplier,
            combined_multiplier,
        });
        start = end;
    }

    let mut home = Accumulator::default();
    let mut workplace = Accumulator::default();
    for contribution in &contributions {
        match contribution.kind {
            SettlementTaxKind::Home => home.push(contribution)?,
            SettlementTaxKind::Workplace => workplace.push(contribution)?,
        }
    }
    let home = kind_total(home)?;
    let workplace = kind_total(workplace)?;

    Ok(SettlementTaxResolution {
        rows,
        home,
        workplace,
    })
}

fn kind_total(acc: Accumulator) -> Result<SettlementTaxKindTotal, SettlementTaxError> {
    let (weight, base_multiplier, combined_multiplier) = acc.finish()?;
    Ok(SettlementTaxKindTotal {
        weight,
        base_multiplier,
        combined_multiplier,
    })
}

fn map_error(error: TaxCompositionError) -> SettlementTaxError {
    match error {
        TaxCompositionError::InvalidMultiplier { multiplier } => {
            SettlementTaxError::InvalidMultiplier { multiplier }
        }
        TaxCompositionError::InvalidSettlementRate { rate } => {
            SettlementTaxError::InvalidRate { rate }
        }
        TaxCompositionError::NonFiniteResult => SettlementTaxError::NonFiniteResult,
    }
}

#[derive(Debug, Clone, Copy)]
struct Contribution {
    kind: SettlementTaxKind,
    settlement: Option<u64>,
    rate: u16,
    weight: u64,
    base: f64,
    combined: f64,
    x: i32,
    z: i32,
}

#[derive(Debug, Clone, Copy, Default)]
struct Accumulator {
    weight: u64,
    base_sum: f64,
    combined_sum: f64,
}

impl Accumulator {
    fn push(&mut self, contribution: &Contribution) -> Result<(), SettlementTaxError> {
        self.weight = self
            .weight
            .checked_add(contribution.weight)
            .ok_or(SettlementTaxError::WeightOverflow)?;
        self.base_sum += contribution.weight as f64 * contribution.base;
        self.combined_sum += contribution.weight as f64 * contribution.combined;
        Ok(())
    }

    fn finish(self) -> Result<(u64, f64, f64), SettlementTaxError> {
        if self.weight == 0 {
            return Ok((0, 1.0, 1.0));
        }
        if !self.base_sum.is_finite() || !self.combined_sum.is_finite() {
            return Err(SettlementTaxError::NonFiniteResult);
        }
        let weight = self.weight as f64;
        let base_multiplier = self.base_sum / weight;
        let combined_multiplier = self.combined_sum / weight;
        if !base_multiplier.is_finite() || !combined_multiplier.is_finite() {
            return Err(SettlementTaxError::NonFiniteResult);
        }
        Ok((self.weight, base_multiplier, combined_multiplier))
    }
}

#[cfg(test)]
mod tests {
    use super::{
        resolve_settlement_tax, SettlementTaxError, SettlementTaxKind, SettlementTaxSite,
        SETTLEMENT_TAX_CAP,
    };
    use crate::player::PlayerId;
    use crate::settlement::{SettlementRequest, SettlementStore, MAX_SETTLEMENT_TAX_RATE};

    const SEED: u64 = 2026;

    fn store_with(entries: &[(i32, i32, u32, u16)]) -> SettlementStore {
        let mut store = SettlementStore::new(SEED);
        let actor = PlayerId::new(1).expect("player id");
        for (index, (x, z, radius, rate)) in entries.iter().enumerate() {
            let found = store
                .found(&SettlementRequest {
                    name: format!("Settlement {index}"),
                    owner: "player".to_string(),
                    center: [*x, *z],
                    radius_m: *radius,
                })
                .expect("found");
            store.claim(actor, found.id, 0).expect("claim");
            if *rate != 0 {
                store
                    .set_tax_rate(actor, found.id, *rate)
                    .expect("tax rate");
            }
        }
        store
    }

    fn assert_close(actual: f64, expected: f64) {
        assert!(
            (actual - expected).abs() <= 1.0e-12,
            "expected {expected}, got {actual}"
        );
    }

    fn single_row(store: &SettlementStore, site: SettlementTaxSite) -> super::SettlementTaxRow {
        let resolution = resolve_settlement_tax(Some(store), SEED, &[site]).expect("resolves");
        assert_eq!(resolution.rows.len(), 1);
        resolution.rows[0]
    }

    #[test]
    fn empty_sites_are_neutral() {
        let resolution = resolve_settlement_tax(None, SEED, &[]).expect("resolves");
        assert!(resolution.rows.is_empty());
        assert_eq!(resolution.home.weight, 0);
        assert_eq!(resolution.home.base_multiplier, 1.0);
        assert_eq!(resolution.home.combined_multiplier, 1.0);
        assert_eq!(resolution.workplace.weight, 0);
        assert_eq!(resolution.workplace.combined_multiplier, 1.0);
    }

    #[test]
    fn zero_rate_preserves_the_base_multiplier() {
        let store = store_with(&[(0, 0, 32, 0)]);
        let row = single_row(&store, SettlementTaxSite::home(0, 0, 1.5, 100));

        assert_eq!(row.settlement, Some(1));
        assert_eq!(row.rate, 0);
        assert_eq!(row.weight, 100);
        assert_eq!(row.base_multiplier, 1.5);
        assert_eq!(row.combined_multiplier, 1.5);
    }

    #[test]
    fn hundred_percent_rate_doubles_the_multiplier() {
        let store = store_with(&[(0, 0, 32, 100)]);
        let row = single_row(&store, SettlementTaxSite::home(0, 0, 1.5, 10));

        assert_eq!(row.rate, 100);
        assert_eq!(row.base_multiplier, 1.5);
        assert_eq!(row.combined_multiplier, 3.0);
    }

    #[test]
    fn fractional_factors_are_weighted_without_rounding() {
        let store = store_with(&[(0, 0, 64, 50)]);
        let sites = [
            SettlementTaxSite::home(0, 0, 1.0, 1),
            SettlementTaxSite::home(10, 10, 2.0, 3),
        ];
        let resolution = resolve_settlement_tax(Some(&store), SEED, &sites).expect("resolves");

        // Base: (1*1.0 + 3*2.0) / 4 = 1.75.
        // Combined at 50%: (1*1.5 + 3*3.0) / 4 = 2.625.
        assert_eq!(resolution.home.weight, 4);
        assert_eq!(resolution.home.base_multiplier, 1.75);
        assert_eq!(resolution.home.combined_multiplier, 2.625);
        assert_eq!(resolution.rows[0].combined_multiplier, 2.625);

        let thirty_three = store_with(&[(0, 0, 32, 33)]);
        let row = single_row(&thirty_three, SettlementTaxSite::home(0, 0, 1.0, 1));
        assert_close(row.combined_multiplier, 1.33);
    }

    #[test]
    fn outside_every_settlement_is_neutral() {
        let store = store_with(&[(0, 0, 16, 100)]);
        let row = single_row(&store, SettlementTaxSite::home(17, 0, 2.0, 50));

        assert_eq!(row.settlement, None);
        assert_eq!(row.rate, 0);
        assert_eq!(row.weight, 50);
        assert_eq!(row.base_multiplier, 2.0);
        assert_eq!(row.combined_multiplier, 2.0);
    }

    #[test]
    fn nearest_settlement_wins_and_exact_ties_use_lower_id() {
        // Both circles contain x = 5 at the same distance: id 1 wins.
        let store = store_with(&[(0, 0, 100, 20), (10, 0, 100, 50)]);
        let tie = single_row(&store, SettlementTaxSite::home(5, 0, 1.0, 1));
        assert_eq!(tie.settlement, Some(1));
        assert_eq!(tie.rate, 20);

        // x = 9 is nearer to id 2, so it is not a lower-id or smallest-id rule.
        let nearest = single_row(&store, SettlementTaxSite::home(9, 0, 1.0, 1));
        assert_eq!(nearest.settlement, Some(2));
        assert_eq!(nearest.rate, 50);

        // A smaller id with a farther centre loses to a larger, nearer id.
        let nested = store_with(&[(0, 0, 100, 20), (10, 0, 20, 50)]);
        let inner = single_row(&nested, SettlementTaxSite::home(12, 0, 1.0, 1));
        assert_eq!(inner.settlement, Some(2));
        assert_eq!(inner.rate, 50);
    }

    #[test]
    fn cap_is_per_location_not_on_the_mean() {
        let store = store_with(&[(0, 0, 64, 100), (100, 0, 64, 0)]);
        let sites = [
            SettlementTaxSite::home(0, 0, 4.0, 100),
            SettlementTaxSite::home(100, 0, 0.5, 300),
        ];
        let resolution = resolve_settlement_tax(Some(&store), SEED, &sites).expect("resolves");

        assert_eq!(resolution.home.base_multiplier, 1.375);
        // (100*8.0 + 300*0.5) / 400 = 2.375, below the 8.0 per-location cap.
        assert_eq!(resolution.home.combined_multiplier, 2.375);
        assert_eq!(resolution.rows[0].combined_multiplier, 8.0);

        let capped = single_row(&store, SettlementTaxSite::home(0, 0, 4.0, 100));
        assert_eq!(capped.combined_multiplier, SETTLEMENT_TAX_CAP);
    }

    #[test]
    fn homes_and_workplaces_are_weighted_separately() {
        let store = store_with(&[(0, 0, 64, 0)]);
        let sites = [
            SettlementTaxSite::home(0, 0, 2.0, 100),
            SettlementTaxSite::workplace(0, 0, 0.5, 10),
        ];
        let resolution = resolve_settlement_tax(Some(&store), SEED, &sites).expect("resolves");

        assert_eq!(resolution.home.weight, 100);
        assert_eq!(resolution.home.combined_multiplier, 2.0);
        assert_eq!(resolution.workplace.weight, 10);
        assert_eq!(resolution.workplace.combined_multiplier, 0.5);
        assert_eq!(
            resolution
                .total(SettlementTaxKind::Home)
                .combined_multiplier,
            2.0
        );
        assert_eq!(
            resolution
                .total(SettlementTaxKind::Workplace)
                .combined_multiplier,
            0.5
        );
        assert_eq!(resolution.rows_for(SettlementTaxKind::Home).count(), 1);
        assert_eq!(resolution.rows_for(SettlementTaxKind::Workplace).count(), 1);
        assert_eq!(
            resolution
                .rows_for(SettlementTaxKind::Workplace)
                .next()
                .and_then(|row| row.settlement),
            Some(1)
        );
    }

    #[test]
    fn unowned_missing_and_foreign_stores_are_neutral() {
        let mut unowned = SettlementStore::new(SEED);
        unowned
            .found(&SettlementRequest {
                name: "Unowned".to_string(),
                owner: "player".to_string(),
                center: [0, 0],
                radius_m: 32,
            })
            .expect("found");

        let site = SettlementTaxSite::home(0, 0, 2.0, 4);
        for (store, seed) in [
            (Some(&unowned), SEED),
            (None, SEED),
            (Some(&unowned), SEED + 1),
        ] {
            let resolution = resolve_settlement_tax(store, seed, &[site]).expect("resolves");
            assert_eq!(resolution.rows[0].settlement, None);
            assert_eq!(resolution.rows[0].rate, 0);
            assert_eq!(resolution.rows[0].combined_multiplier, 2.0);
            assert_eq!(resolution.home.combined_multiplier, 2.0);
        }
    }

    #[test]
    fn zero_weight_sites_are_validated_but_contribute_nothing() {
        let store = store_with(&[(0, 0, 32, 100)]);
        let zero = [SettlementTaxSite::home(0, 0, 1.0, 0)];
        let resolution = resolve_settlement_tax(Some(&store), SEED, &zero).expect("resolves");
        assert!(resolution.rows.is_empty());
        assert_eq!(resolution.home.weight, 0);
        assert_eq!(resolution.home.combined_multiplier, 1.0);

        let invalid = [SettlementTaxSite::home(0, 0, f64::NAN, 0)];
        let error = resolve_settlement_tax(Some(&store), SEED, &invalid)
            .expect_err("zero weight does not skip validation");
        assert_eq!(error.code(), "settlement.tax.invalid_multiplier");
        assert!(matches!(
            error,
            SettlementTaxError::InvalidMultiplier { .. }
        ));
    }

    #[test]
    fn invalid_rate_multiplier_and_non_finite_results_have_stable_codes() {
        let mut store = store_with(&[(0, 0, 32, 0)]);
        store.settlements[0].tax_rate = MAX_SETTLEMENT_TAX_RATE + 1;
        let bad_rate =
            resolve_settlement_tax(Some(&store), SEED, &[SettlementTaxSite::home(0, 0, 1.0, 1)])
                .expect_err("rate is rejected");
        assert_eq!(bad_rate, SettlementTaxError::InvalidRate { rate: 101 });
        assert_eq!(bad_rate.code(), "settlement.tax.invalid_rate");

        for bad in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY, -1.0] {
            let error =
                resolve_settlement_tax(None, SEED, &[SettlementTaxSite::home(0, 0, bad, 1)])
                    .expect_err("multiplier is rejected");
            assert_eq!(error.code(), "settlement.tax.invalid_multiplier");
            assert!(matches!(
                error,
                SettlementTaxError::InvalidMultiplier { .. }
            ));
        }

        let overflow = resolve_settlement_tax(
            None,
            SEED,
            &[SettlementTaxSite::home(0, 0, f64::MAX, u64::MAX)],
        )
        .expect_err("weighted sum overflows");
        assert_eq!(overflow, SettlementTaxError::NonFiniteResult);
        assert_eq!(overflow.code(), "settlement.tax.non_finite_result");
    }

    #[test]
    fn weight_overflow_is_reported() {
        let error = resolve_settlement_tax(
            None,
            SEED,
            &[
                SettlementTaxSite::home(0, 0, 1.0, u64::MAX),
                SettlementTaxSite::home(1, 0, 1.0, 1),
            ],
        )
        .expect_err("weight total overflows");
        assert_eq!(error, SettlementTaxError::WeightOverflow);
        assert_eq!(error.code(), "settlement.tax.weight_overflow");
    }

    #[test]
    fn site_order_does_not_change_rows_or_totals() {
        let store = store_with(&[(0, 0, 100, 25), (40, 0, 100, 80)]);
        let sites = [
            SettlementTaxSite::home(0, 0, 1.5, 100),
            SettlementTaxSite::workplace(0, 0, 0.5, 10),
            SettlementTaxSite::home(40, 0, 2.0, 25),
            SettlementTaxSite::workplace(40, 0, 4.0, 20),
            SettlementTaxSite::home(200, 0, 1.25, 7),
        ];
        let forward = resolve_settlement_tax(Some(&store), SEED, &sites).expect("resolves");

        let mut reversed = sites;
        reversed.reverse();
        let reversed = resolve_settlement_tax(Some(&store), SEED, &reversed).expect("resolves");

        let rotated = [sites[2], sites[4], sites[0], sites[3], sites[1]];
        let rotated = resolve_settlement_tax(Some(&store), SEED, &rotated).expect("resolves");

        assert_eq!(forward, reversed);
        assert_eq!(forward, rotated);
    }
}
