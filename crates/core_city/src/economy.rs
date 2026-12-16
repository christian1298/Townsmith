//! Simple city treasury: taxes, wages, upkeep, and bankruptcy.
//!
//! Phase 3.6 is deliberately a city-level cash-flow ledger, not a full economy.
//! Income is a per-resident and per-job tax; expenses are gross wages from the
//! household runtime, per-building upkeep, and loan service. Construction
//! draw-down and simple loans are included; trade and household finance arrive
//! later.

use serde::{Deserialize, Serialize};

use crate::population::WAGE_PER_WORKER_PER_DAY;

/// Current economy save format.
pub const ECONOMY_FORMAT_VERSION: u16 = 1;

/// Seconds in one game day.
pub const DAY_SECONDS: f64 = 86_400.0;

/// Starting treasury for a new city.
pub const STARTING_BALANCE: f64 = 100_000.0;

/// Default resident tax per game day.
pub const DEFAULT_TAX_PER_RESIDENT_PER_DAY: f64 = 8.0;

/// Default business tax per employed job per game day.
pub const DEFAULT_BUSINESS_TAX_PER_JOB_PER_DAY: f64 = 4.0;

/// Default upkeep per completed building per game day.
pub const DEFAULT_UPKEEP_PER_BUILDING_PER_DAY: f64 = 5.0;

/// Default upkeep per utility site per game day.
pub const DEFAULT_UTILITY_UPKEEP_PER_SITE_PER_DAY: f64 = 2.0;

/// Default upkeep per civic service site per game day.
pub const DEFAULT_SERVICE_UPKEEP_PER_SITE_PER_DAY: f64 = 5.0;

/// Upper bound for one infrastructure site's daily upkeep.
pub const MAX_INFRASTRUCTURE_UPKEEP_PER_SITE_PER_DAY: f64 = 1_000.0;

/// Smallest accepted district-policy tax weight.
///
/// This matches the smallest stored district tax multiplier.
pub const MIN_POLICY_TAX_WEIGHT: f64 = 0.25;

/// Largest accepted district-policy tax weight.
///
/// This matches the largest stored district tax multiplier.
pub const MAX_POLICY_TAX_WEIGHT: f64 = 4.0;

/// Smallest accepted district-policy service-funding weight.
///
/// This matches the smallest stored district service-funding multiplier.
pub const MIN_POLICY_SERVICE_WEIGHT: f64 = 0.0;

/// Largest accepted district-policy service-funding weight.
///
/// This matches the largest stored district service-funding multiplier.
pub const MAX_POLICY_SERVICE_WEIGHT: f64 = 2.0;

/// Balance at or below which the city is flagged bankrupt.
pub const BANKRUPTCY_THRESHOLD: f64 = -50_000.0;

/// Upper bound for a simulated economy step.
pub const MAX_ECONOMY_TICK_SECONDS: f64 = 86_400.0;

/// Maximum principal for one loan.
pub const MAX_LOAN: f64 = 250_000.0;

/// Maximum outstanding debt across all loans.
pub const MAX_TOTAL_DEBT: f64 = 500_000.0;

/// Maximum active loans in one treasury.
pub const MAX_LOANS: usize = 8;

/// Default loan interest per game day.
pub const DEFAULT_LOAN_RATE_PER_DAY: f64 = 0.0005;

/// Default loan term in game days.
pub const DEFAULT_LOAN_TERM_DAYS: f64 = 365.0;

/// Upper bound for a loan interest rate.
pub const MAX_LOAN_RATE_PER_DAY: f64 = 0.01;

/// Upper bound for a loan term in game days.
pub const MAX_LOAN_TERM_DAYS: f64 = 3_650.0;

/// One outstanding loan with simple per-day interest and principal.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Loan {
    /// Original amount borrowed.
    pub principal: f64,
    /// Outstanding principal.
    pub balance: f64,
    /// Interest charged per game day on the outstanding balance.
    pub rate_per_day: f64,
    /// Principal repaid per game day.
    pub payment_per_day: f64,
}

/// One early-repayment outcome returned by [`Economy::repay_loan`].
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct LoanRepayment {
    /// Amount actually debited from the treasury, capped at the loan balance.
    pub charged: f64,
    /// Principal still outstanding on the repaid loan (`0.0` when paid off).
    pub remaining_principal: f64,
    /// Whether the loan was removed from the active loan list.
    pub paid_off: bool,
    /// Number of active loans after the repayment.
    pub loan_count: usize,
    /// Treasury balance after the repayment.
    pub balance: f64,
    /// Total outstanding principal across all active loans after repayment.
    pub debt: f64,
}

/// Stable refusal codes for [`Economy::repay_loan`].
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum LoanRepaymentError {
    /// The requested amount is zero, negative, non-finite, or unrepresentable.
    InvalidAmount,
    /// The requested loan index does not refer to an active loan.
    NoActiveLoan,
    /// A bankrupt city cannot repay early.
    Bankrupt,
    /// The treasury balance cannot cover the capped repayment charge.
    InsufficientFunds,
}

impl LoanRepaymentError {
    /// Stable bridge-facing error code.
    #[must_use]
    pub const fn code(self) -> &'static str {
        match self {
            Self::InvalidAmount => "invalid_amount",
            Self::NoActiveLoan => "no_active_loan",
            Self::Bankrupt => "bankrupt",
            Self::InsufficientFunds => "insufficient_funds",
        }
    }
}

impl std::fmt::Display for LoanRepaymentError {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::InvalidAmount => {
                write!(formatter, "repayment amount must be positive and finite")
            }
            Self::NoActiveLoan => write!(formatter, "no active loan at that index"),
            Self::Bankrupt => write!(formatter, "a bankrupt city cannot repay loans"),
            Self::InsufficientFunds => write!(formatter, "the treasury cannot cover the repayment"),
        }
    }
}

impl std::error::Error for LoanRepaymentError {}

/// One treasury record.
#[derive(Debug, Clone, PartialEq, Serialize, Deserialize)]
pub struct Economy {
    /// Save format version.
    pub format_version: u16,
    /// World seed.
    pub seed: u64,
    /// Cash balance in abstract cost units.
    pub balance: f64,
    /// Tax per resident per game day.
    pub tax_per_resident_per_day: f64,
    /// Business tax per employed job per game day.
    pub business_tax_per_job_per_day: f64,
    /// Upkeep per completed building per game day.
    pub upkeep_per_building_per_day: f64,
    /// Upkeep per utility site per game day.
    ///
    /// Older saves load the default. The default is omitted from serialization
    /// so existing economy and city-loop checksums stay pinned.
    #[serde(
        default = "default_utility_upkeep_per_site_per_day",
        skip_serializing_if = "utility_upkeep_is_default"
    )]
    pub utility_upkeep_per_site_per_day: f64,
    /// Upkeep per civic service site per game day.
    ///
    /// Older saves load the default. The default is omitted from serialization
    /// so existing economy and city-loop checksums stay pinned.
    #[serde(
        default = "default_service_upkeep_per_site_per_day",
        skip_serializing_if = "service_upkeep_is_default"
    )]
    pub service_upkeep_per_site_per_day: f64,
    /// Construction spending accumulated so far.
    pub construction_spent: f64,
    /// Simulated economy days.
    pub days_elapsed: f64,
    /// Whether the balance is at or below the bankruptcy threshold.
    pub bankrupt: bool,
    /// Outstanding loans. Older saves load with no debt.
    #[serde(default)]
    pub loans: Vec<Loan>,
    /// Settlement tax accrued per game day, in cost units.
    ///
    /// This is the persisted D-039 surcharge snapshot that a treasury consumer
    /// stores before a gap, so dormant catch-up applies the stored rate for
    /// each simulated day instead of repricing the whole gap at the current UI
    /// rate. Older saves load `0`, and a zero value is omitted from
    /// serialization, so legacy economy JSON and checksums stay byte-identical.
    #[serde(default, skip_serializing_if = "settlement_tax_surcharge_is_zero")]
    settlement_tax_per_day: SettlementTaxSurcharge,
    /// Cumulative settlement tax credited to the treasury, in cost units.
    ///
    /// Revenue only; settlement tax never increases upkeep or expenses. Older
    /// saves load `0`, and a zero value is omitted from serialization.
    #[serde(default, skip_serializing_if = "settlement_tax_surcharge_is_zero")]
    settlement_tax_collected: SettlementTaxSurcharge,
    /// Settlement tax accrued but not yet credited, in cost units.
    ///
    /// Whole units are promoted at a game-day boundary; the fraction carries
    /// into the next day, so rounding never mints or loses revenue. Older
    /// saves load `0`, and a zero value is omitted from serialization.
    #[serde(default, skip_serializing_if = "settlement_tax_surcharge_is_zero")]
    settlement_tax_pending: SettlementTaxSurcharge,
}

/// Daily operating upkeep totals for utility and civic service sites.
///
/// The bridge builds this from
/// [`UtilityStore::total_upkeep_per_day`](crate::utilities::UtilityStore::total_upkeep_per_day)
/// and
/// [`ServiceStore::total_upkeep_per_day`](crate::services::ServiceStore::total_upkeep_per_day)
/// so the treasury charges the real per-kind and per-tier catalog costs
/// instead of one aggregate per-site rate. Totals must be finite and
/// non-negative; [`InfrastructureCosts::new`] is the only public constructor.
#[derive(Debug, Clone, Copy, PartialEq, Default)]
pub struct InfrastructureCosts {
    utility_per_day: f64,
    service_per_day: f64,
}

impl InfrastructureCosts {
    /// No utility or civic service upkeep.
    pub const ZERO: Self = Self {
        utility_per_day: 0.0,
        service_per_day: 0.0,
    };

    /// Validate daily upkeep totals from the utility and service stores.
    ///
    /// Negative and non-finite totals are rejected so a corrupt store cannot
    /// turn upkeep into income or poison the treasury with NaN.
    pub fn new(utility_per_day: f64, service_per_day: f64) -> Result<Self, EconomyError> {
        if !utility_per_day.is_finite() || utility_per_day < 0.0 {
            return Err(EconomyError::Invalid("utility infrastructure upkeep"));
        }
        if !service_per_day.is_finite() || service_per_day < 0.0 {
            return Err(EconomyError::Invalid("service infrastructure upkeep"));
        }
        Ok(Self {
            utility_per_day,
            service_per_day,
        })
    }

    /// Utility upkeep per game day.
    #[must_use]
    pub fn utility_per_day(self) -> f64 {
        self.utility_per_day
    }

    /// Civic service upkeep per game day.
    #[must_use]
    pub fn service_per_day(self) -> f64 {
        self.service_per_day
    }

    /// Combined utility and civic service upkeep per game day.
    #[must_use]
    pub fn total_per_day(self) -> f64 {
        self.utility_per_day + self.service_per_day
    }
}

/// Weighted resident and business tax multipliers derived from district
/// policies.
///
/// The bridge computes a residents-weighted average of the district tax
/// multipliers that apply to completed homes and a staffing-weighted average
/// for completed workplaces, then passes the result to
/// [`Economy::tick_with_policy_taxes`]. [`Self::ONE`] is the neutral weight and
/// keeps the legacy income expression exact.
///
/// Weights are derived data: they add no field to [`Economy`] and are never
/// persisted, so the economy save format and checksum do not move.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct PolicyTaxWeights {
    resident: f64,
    business: f64,
}

impl PolicyTaxWeights {
    /// Neutral weights that leave both tax sides unchanged.
    pub const ONE: Self = Self {
        resident: 1.0,
        business: 1.0,
    };

    /// Validate resident and business tax weights.
    ///
    /// Both values must be finite and inside `0.25..=4.0`, matching the stored
    /// district tax-multiplier range. Invalid values are rejected so a corrupt
    /// bridge payload cannot zero taxes or mint income.
    pub fn new(resident: f64, business: f64) -> Result<Self, EconomyError> {
        if !resident.is_finite()
            || !(MIN_POLICY_TAX_WEIGHT..=MAX_POLICY_TAX_WEIGHT).contains(&resident)
        {
            return Err(EconomyError::Invalid("resident policy tax weight"));
        }
        if !business.is_finite()
            || !(MIN_POLICY_TAX_WEIGHT..=MAX_POLICY_TAX_WEIGHT).contains(&business)
        {
            return Err(EconomyError::Invalid("business policy tax weight"));
        }
        Ok(Self { resident, business })
    }

    /// Weight applied to resident tax income.
    #[must_use]
    pub fn resident(self) -> f64 {
        self.resident
    }

    /// Weight applied to business tax income.
    #[must_use]
    pub fn business(self) -> f64 {
        self.business
    }

    /// Whether both weights are exactly neutral.
    ///
    /// A neutral tick runs the legacy income expression instead of the
    /// weighted one, so the pinned city-loop checksums stay byte-identical.
    #[must_use]
    pub fn is_neutral(self) -> bool {
        self.resident == 1.0 && self.business == 1.0
    }
}

/// Weighted service-funding multiplier derived from district policies.
///
/// The bridge averages the district `service_funding` values that apply to
/// completed civic service sites, then passes the result to
/// [`Economy::tick_with_policy_weights`]. [`Self::ONE`] is the neutral weight
/// and keeps the legacy infrastructure expression exact. Utilities are not
/// affected.
///
/// Weights are derived data: they add no field to [`Economy`] and are never
/// persisted, so the economy save format and checksum do not move.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct PolicyServiceWeight {
    value: f64,
}

impl PolicyServiceWeight {
    /// Neutral weight that leaves service upkeep unchanged.
    pub const ONE: Self = Self { value: 1.0 };

    /// Validate a service-funding weight.
    ///
    /// The value must be finite and inside `0.0..=2.0`, matching the stored
    /// district service-funding range. Invalid values are rejected so a corrupt
    /// bridge payload cannot zero or inflate service upkeep.
    pub fn new(value: f64) -> Result<Self, EconomyError> {
        if !value.is_finite()
            || !(MIN_POLICY_SERVICE_WEIGHT..=MAX_POLICY_SERVICE_WEIGHT).contains(&value)
        {
            return Err(EconomyError::Invalid("policy service funding weight"));
        }
        Ok(Self { value })
    }

    /// Weight applied to civic service upkeep.
    #[must_use]
    pub fn value(self) -> f64 {
        self.value
    }

    /// Whether the weight is exactly neutral.
    ///
    /// A neutral tick runs the legacy infrastructure expression instead of the
    /// weighted one, so the pinned city-loop checksums stay byte-identical.
    #[must_use]
    pub fn is_neutral(self) -> bool {
        self.value == 1.0
    }
}

/// Result of one economy tick.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct EconomyTick {
    /// Taxes collected this tick.
    pub income: f64,
    /// Loans plus wages and upkeep accumulated this tick.
    pub expenses: f64,
    /// Infrastructure upkeep (utility plus service sites) this tick.
    pub infrastructure: f64,
    /// Balance after the tick.
    pub balance: f64,
    /// Simulated days after the tick.
    pub days_elapsed: f64,
    /// Interest paid this tick.
    pub loan_interest: f64,
    /// Loan principal repaid this tick.
    pub loan_principal: f64,
    /// Outstanding debt after the tick.
    pub debt: f64,
    /// Bankruptcy flag after the tick.
    pub bankrupt: bool,
}

/// A validated, non-negative settlement-tax amount in cost units.
///
/// Settlement tax is D-039 revenue only. The treasury stores the resolved
/// daily amount, the cumulative collected total, and the accrued-but-unpaid
/// remainder as this type. The type is private to this module: callers use the
/// `f64` setters and getters on [`Economy`], so an invalid value cannot enter
/// the ledger through the public API. It serializes as a bare number, and zero
/// fields are omitted, so legacy saves and checksums do not move.
#[derive(Debug, Clone, Copy, Default, PartialEq, Serialize, Deserialize)]
#[serde(transparent)]
struct SettlementTaxSurcharge(f64);

impl SettlementTaxSurcharge {
    /// No settlement tax.
    const ZERO: Self = Self(0.0);

    /// Validate a settlement-tax amount.
    ///
    /// Negative and non-finite amounts are rejected: settlement tax is revenue
    /// only, so a corrupt caller cannot turn it into an expense or poison the
    /// balance with `NaN`.
    fn new(amount: f64) -> Result<Self, EconomyError> {
        if !amount.is_finite() || amount < 0.0 {
            return Err(EconomyError::Invalid("settlement tax amount"));
        }
        Ok(Self(amount))
    }

    /// The stored amount in cost units.
    const fn amount(self) -> f64 {
        self.0
    }

    /// Whether the amount is exactly zero.
    const fn is_zero(self) -> bool {
        self.0 == 0.0
    }

    /// Whether a deserialized amount satisfies the constructor invariant.
    fn is_valid(self) -> bool {
        self.0.is_finite() && self.0 >= 0.0
    }
}

impl Economy {
    /// Create a new city treasury with the starting balance and default rates.
    #[must_use]
    pub fn new(seed: u64) -> Self {
        Self {
            format_version: ECONOMY_FORMAT_VERSION,
            seed,
            balance: STARTING_BALANCE,
            tax_per_resident_per_day: DEFAULT_TAX_PER_RESIDENT_PER_DAY,
            business_tax_per_job_per_day: DEFAULT_BUSINESS_TAX_PER_JOB_PER_DAY,
            upkeep_per_building_per_day: DEFAULT_UPKEEP_PER_BUILDING_PER_DAY,
            utility_upkeep_per_site_per_day: DEFAULT_UTILITY_UPKEEP_PER_SITE_PER_DAY,
            service_upkeep_per_site_per_day: DEFAULT_SERVICE_UPKEEP_PER_SITE_PER_DAY,
            construction_spent: 0.0,
            days_elapsed: 0.0,
            bankrupt: false,
            loans: Vec::new(),
            settlement_tax_per_day: SettlementTaxSurcharge::ZERO,
            settlement_tax_collected: SettlementTaxSurcharge::ZERO,
            settlement_tax_pending: SettlementTaxSurcharge::ZERO,
        }
    }

    /// Set tax rates. Values are clamped to a finite 0..=100 range.
    pub fn set_taxes(&mut self, resident: f64, business: f64) {
        self.tax_per_resident_per_day = clamp_rate(resident);
        self.business_tax_per_job_per_day = clamp_rate(business);
    }

    /// Set utility and civic service upkeep per site per game day.
    ///
    /// Values are clamped to a finite 0..=1,000 range.
    pub fn set_infrastructure_upkeep(&mut self, utility: f64, service: f64) {
        self.utility_upkeep_per_site_per_day = clamp_infrastructure_upkeep(utility);
        self.service_upkeep_per_site_per_day = clamp_infrastructure_upkeep(service);
    }

    /// Set the settlement-tax amount per game day, in cost units.
    ///
    /// Settlement tax is D-039 revenue only. The value must be finite and
    /// non-negative. Unlike [`Self::set_taxes`] this does not clamp, because
    /// the amount is resolved from a settlement and district composition
    /// elsewhere and a bad value is a caller bug, not player input.
    ///
    /// # Errors
    ///
    /// Returns [`EconomyError::Invalid`] for a negative, `NaN`, or infinite
    /// amount.
    pub fn set_settlement_tax_per_day(&mut self, amount: f64) -> Result<(), EconomyError> {
        self.settlement_tax_per_day = SettlementTaxSurcharge::new(amount)?;
        Ok(())
    }

    /// Settlement-tax amount per game day, in cost units.
    #[must_use]
    pub fn settlement_tax_per_day(&self) -> f64 {
        self.settlement_tax_per_day.amount()
    }

    /// Cumulative settlement tax credited to the treasury, in cost units.
    #[must_use]
    pub fn settlement_tax_collected(&self) -> f64 {
        self.settlement_tax_collected.amount()
    }

    /// Settlement tax accrued but not yet credited, in cost units.
    #[must_use]
    pub fn settlement_tax_pending(&self) -> f64 {
        self.settlement_tax_pending.amount()
    }

    /// Accrue and promote settlement tax up to the current [`Self::days_elapsed`].
    ///
    /// `before_days` is the `days_elapsed` watermark from before the economy
    /// tick that just ran. The call:
    ///
    /// 1. accrues `settlement_tax_per_day × (days_elapsed − before_days)` into
    ///    the pending balance at the stored rate, so a mid-day rate change
    ///    splits the day instead of repricing simulated time;
    /// 2. if at least one whole game-day boundary was crossed, promotes the
    ///    integer part of the pending balance into [`Self::balance`] and
    ///    [`Self::settlement_tax_collected`], carrying the fraction;
    /// 3. recomputes [`Self::bankrupt`] from the credited balance.
    ///
    /// Paused time (`before_days == days_elapsed`), a non-finite or reversed
    /// watermark, and a zero rate on a clean ledger all return `0.0` and
    /// change nothing. A zero rate stops new accrual, but tax that accrued
    /// before the rate was cleared is still promoted at the next day boundary.
    /// Dormant catch-up applies the persisted rate to every simulated day, so
    /// a 30-day gap collects 30 stored days in one promotion.
    ///
    /// Returns the whole settlement-tax amount credited to the balance. The
    /// call adds no [`EconomyTick`] field, so the legacy tick payload, save
    /// JSON, and pinned checksums are unchanged.
    ///
    /// # Examples
    ///
    /// ```
    /// use core_city::{Economy, DAY_SECONDS};
    ///
    /// let mut economy = Economy::new(2026);
    /// economy
    ///     .set_settlement_tax_per_day(12.5)
    ///     .expect("valid amount");
    /// let before = economy.days_elapsed;
    /// economy.tick(DAY_SECONDS, 0, 0, 0);
    ///
    /// // One gameday at 12.5 credits 12; the 0.5 carries.
    /// assert_eq!(economy.collect_settlement_tax(before), 12.0);
    /// assert_eq!(economy.settlement_tax_pending(), 0.5);
    /// ```
    pub fn collect_settlement_tax(&mut self, before_days: f64) -> f64 {
        // A stale or corrupt watermark must not collect a guessed amount.
        if !before_days.is_finite() || before_days < 0.0 || before_days > self.days_elapsed {
            return 0.0;
        }
        let elapsed = self.days_elapsed - before_days;
        if elapsed <= 0.0 {
            return 0.0;
        }

        // Accrual uses the stored rate. A caller that collects after every
        // tick therefore prices each slice at the rate in force for that
        // slice, and a rate change is never retroactive.
        if !self.settlement_tax_per_day.is_zero() {
            let accrued = self.settlement_tax_per_day.amount() * elapsed;
            let Ok(pending) =
                SettlementTaxSurcharge::new(self.settlement_tax_pending.amount() + accrued)
            else {
                return 0.0;
            };
            self.settlement_tax_pending = pending;
        }

        // Collection happens once per whole game day, driven by the persisted
        // `days_elapsed`, not wall time.
        if self.days_elapsed.floor() <= before_days.floor() {
            return 0.0;
        }

        let pending = self.settlement_tax_pending.amount();
        let whole = pending.floor();
        if whole <= 0.0 {
            return 0.0;
        }
        let collected = self.settlement_tax_collected.amount() + whole;
        let balance = self.balance + whole;
        if !collected.is_finite() || !balance.is_finite() {
            return 0.0;
        }
        let remainder = pending - whole;
        self.settlement_tax_pending =
            SettlementTaxSurcharge::new(remainder).expect("remainder is finite and non-negative");
        self.settlement_tax_collected = SettlementTaxSurcharge::new(collected)
            .expect("collected total is finite and non-negative");
        self.balance = balance;
        self.bankrupt = self.balance <= BANKRUPTCY_THRESHOLD;
        whole
    }

    /// Record construction spending.
    pub fn charge_construction(&mut self, amount: f64) {
        if amount.is_finite() && amount > 0.0 {
            self.construction_spent += amount;
            self.balance -= amount;
            self.bankrupt = self.balance <= BANKRUPTCY_THRESHOLD;
        }
    }

    /// Reverse part or all of a construction charge.
    ///
    /// The bridge uses this only to unwind a placement whose first
    /// installment was charged but whose construction site then rejected the
    /// payment, so the treasury is restored exactly instead of keeping money
    /// with no site behind it.
    ///
    /// The amount must be finite and positive; anything else is ignored, so a
    /// corrupt caller cannot mint money. `construction_spent` is clamped at
    /// zero and the bankruptcy flag is recomputed from the restored balance.
    pub fn refund_construction(&mut self, amount: f64) {
        if !amount.is_finite() || amount <= 0.0 {
            return;
        }
        self.construction_spent = (self.construction_spent - amount).max(0.0);
        self.balance += amount;
        self.bankrupt = self.balance <= BANKRUPTCY_THRESHOLD;
    }

    /// Record road spending against the treasury balance.
    ///
    /// Road construction is infrastructure spending, not a blueprint
    /// installment, so it moves the balance and bankruptcy flag without
    /// changing `construction_spent`. The bridge records the charged amount
    /// per segment and calls [`Self::refund_road`] when that segment is undone.
    pub fn charge_road(&mut self, amount: f64) {
        if amount.is_finite() && amount > 0.0 {
            self.balance -= amount;
            self.bankrupt = self.balance <= BANKRUPTCY_THRESHOLD;
        }
    }

    /// Reverse a road charge exactly. Non-finite or non-positive values are
    /// ignored, so a corrupt caller cannot mint money.
    pub fn refund_road(&mut self, amount: f64) {
        if !amount.is_finite() || amount <= 0.0 {
            return;
        }
        self.balance += amount;
        self.bankrupt = self.balance <= BANKRUPTCY_THRESHOLD;
    }

    /// Credit a one-time grant, such as a population milestone reward.
    ///
    /// Non-finite and non-positive amounts are ignored so a corrupt caller
    /// cannot mint money. The bankruptcy flag is recomputed from the new
    /// balance, exactly like a refund.
    pub fn grant_funds(&mut self, amount: f64) {
        if !amount.is_finite() || amount <= 0.0 {
            return;
        }
        self.balance += amount;
        self.bankrupt = self.balance <= BANKRUPTCY_THRESHOLD;
    }

    /// Charge a road only when the city can currently afford it.
    pub fn try_charge_road(&mut self, amount: f64) -> bool {
        if !amount.is_finite() || amount < 0.0 {
            return false;
        }
        if amount == 0.0 {
            return true;
        }
        if self.bankrupt || self.balance < amount {
            return false;
        }
        self.charge_road(amount);
        true
    }

    /// Charge construction only when the city can currently afford it.
    ///
    /// A bankrupt city cannot start anything new. This keeps placement from
    /// spending money it does not have while leaving direct benchmark setup
    /// free to use [`Self::charge_construction`].
    pub fn try_charge_construction(&mut self, amount: f64) -> bool {
        if !amount.is_finite() || amount < 0.0 {
            return false;
        }
        if amount == 0.0 {
            return true;
        }
        if self.bankrupt || self.balance < amount {
            return false;
        }
        self.charge_construction(amount);
        true
    }

    /// Whether the city can currently afford `amount`.
    #[must_use]
    pub fn can_afford(&self, amount: f64) -> bool {
        amount.is_finite() && amount >= 0.0 && !self.bankrupt && self.balance >= amount
    }

    /// Outstanding principal across all loans.
    #[must_use]
    pub fn debt(&self) -> f64 {
        self.loans.iter().map(|loan| loan.balance).sum()
    }

    /// Interest due per game day at current balances.
    #[must_use]
    pub fn loan_interest_per_day(&self) -> f64 {
        self.loans
            .iter()
            .map(|loan| loan.balance * loan.rate_per_day)
            .sum()
    }

    /// Scheduled principal repayment per game day.
    #[must_use]
    pub fn loan_payment_per_day(&self) -> f64 {
        self.loans
            .iter()
            .map(|loan| loan.payment_per_day.min(loan.balance))
            .sum()
    }

    /// Repay part or all of one active loan early from the treasury balance.
    ///
    /// The `loan_index` is the loan's position in [`Self::loans`], the order
    /// persisted in the save. A positive finite `amount` is charged against
    /// the loan's outstanding principal only: there is no early-repayment
    /// penalty or accrued-interest charge, and an overpayment is capped at the
    /// outstanding balance instead of debiting extra cash. A partial payment
    /// leaves the loan active with a smaller `balance` and the same scheduled
    /// daily payment; a full payoff removes the loan immediately, so the next
    /// tick charges no interest or principal for it.
    ///
    /// Refuses an invalid amount, a missing or already-paid loan, a bankrupt
    /// city, and a balance that cannot cover the capped charge. Refusals leave
    /// the treasury, loans, and checksum untouched.
    pub fn repay_loan(
        &mut self,
        loan_index: usize,
        amount: f64,
    ) -> Result<LoanRepayment, LoanRepaymentError> {
        if !amount.is_finite() || amount <= 0.0 {
            return Err(LoanRepaymentError::InvalidAmount);
        }
        let Some(loan) = self.loans.get(loan_index) else {
            return Err(LoanRepaymentError::NoActiveLoan);
        };
        let outstanding = loan.balance;
        if !outstanding.is_finite() || outstanding <= 0.000_001 {
            return Err(LoanRepaymentError::NoActiveLoan);
        }
        if self.bankrupt {
            return Err(LoanRepaymentError::Bankrupt);
        }
        let paid_off = amount >= outstanding;
        let charged = if paid_off { outstanding } else { amount };
        if !charged.is_finite() || charged <= 0.0 {
            return Err(LoanRepaymentError::InvalidAmount);
        }
        if !self.can_afford(charged) {
            return Err(LoanRepaymentError::InsufficientFunds);
        }
        self.balance -= charged;
        self.bankrupt = self.balance <= BANKRUPTCY_THRESHOLD;
        let remaining_principal = if paid_off {
            self.loans.remove(loan_index);
            0.0
        } else {
            let loan = &mut self.loans[loan_index];
            loan.balance -= charged;
            loan.balance
        };
        Ok(LoanRepayment {
            charged,
            remaining_principal,
            paid_off,
            loan_count: self.loans.len(),
            balance: self.balance,
            debt: self.debt(),
        })
    }

    /// Borrow `amount` with simple per-day interest and a fixed term.
    ///
    /// The bridge uses the default rate and term; the full parameters are
    /// available for tests and later difficulty settings.
    pub fn take_loan(
        &mut self,
        amount: f64,
        rate_per_day: f64,
        term_days: f64,
    ) -> Result<(), EconomyError> {
        if self.bankrupt {
            return Err(EconomyError::Invalid("a bankrupt city cannot borrow"));
        }
        if !amount.is_finite() || amount <= 0.0 || amount > MAX_LOAN {
            return Err(EconomyError::Invalid("loan amount is out of range"));
        }
        if !rate_per_day.is_finite() || !(0.0..=MAX_LOAN_RATE_PER_DAY).contains(&rate_per_day) {
            return Err(EconomyError::Invalid("loan rate is out of range"));
        }
        if !term_days.is_finite() || !(1.0..=MAX_LOAN_TERM_DAYS).contains(&term_days) {
            return Err(EconomyError::Invalid("loan term is out of range"));
        }
        if self.loans.len() >= MAX_LOANS {
            return Err(EconomyError::TooManyLoans(self.loans.len()));
        }
        if self.debt() + amount > MAX_TOTAL_DEBT {
            return Err(EconomyError::Invalid("total debt limit reached"));
        }
        let payment_per_day = amount / term_days;
        if !payment_per_day.is_finite() || payment_per_day <= 0.0 {
            return Err(EconomyError::Invalid("loan payment is out of range"));
        }
        self.loans.push(Loan {
            principal: amount,
            balance: amount,
            rate_per_day,
            payment_per_day,
        });
        self.balance += amount;
        self.bankrupt = self.balance <= BANKRUPTCY_THRESHOLD;
        Ok(())
    }

    /// Advance taxes, wages, upkeep, and loan service by `dt_s` seconds.
    ///
    /// This is the legacy path: it charges no utility or civic service upkeep.
    /// Use [`Self::tick_with_infrastructure`] when the caller knows the site
    /// counts.
    pub fn tick(
        &mut self,
        dt_s: f64,
        population: u64,
        employed: u64,
        completed_buildings: u64,
    ) -> EconomyTick {
        self.tick_with_infrastructure(dt_s, population, employed, completed_buildings, 0, 0)
    }

    /// Advance taxes, wages, building and infrastructure upkeep, and loan
    /// service by `dt_s` seconds.
    ///
    /// This wrapper charges the configured per-site rates. Callers that have
    /// the real catalog totals from the utility and service stores should use
    /// [`Self::tick_with_infrastructure_costs`] to charge the actual per-kind
    /// and per-tier upkeep.
    pub fn tick_with_infrastructure(
        &mut self,
        dt_s: f64,
        population: u64,
        employed: u64,
        completed_buildings: u64,
        utility_sites: u64,
        service_sites: u64,
    ) -> EconomyTick {
        let costs = self.infrastructure_costs(utility_sites, service_sites);
        self.tick_with_infrastructure_costs(dt_s, population, employed, completed_buildings, costs)
    }

    /// Advance taxes, wages, building upkeep, explicit infrastructure costs,
    /// and loan service by `dt_s` seconds.
    ///
    /// `costs` carries the validated daily utility and civic service upkeep
    /// from the stores, so per-kind and per-tier catalog costs are charged
    /// instead of one aggregate rate per site. This is the neutral policy-tax
    /// path; use [`Self::tick_with_policy_taxes`] when the bridge has resolved
    /// district tax weights.
    pub fn tick_with_infrastructure_costs(
        &mut self,
        dt_s: f64,
        population: u64,
        employed: u64,
        completed_buildings: u64,
        costs: InfrastructureCosts,
    ) -> EconomyTick {
        self.tick_with_policy_taxes(
            dt_s,
            population,
            employed,
            completed_buildings,
            costs,
            PolicyTaxWeights::ONE,
        )
    }

    /// Advance taxes, wages, building upkeep, explicit infrastructure costs,
    /// and loan service by `dt_s` seconds with district policy tax weights.
    ///
    /// `weights` scales the resident and business tax sides separately. Neutral
    /// weights execute the legacy income expression verbatim, so a city with no
    /// district policies keeps its existing checksums. Service upkeep stays
    /// neutral in this wrapper; use [`Self::tick_with_policy_weights`] when the
    /// bridge has resolved both tax and service-funding weights.
    pub fn tick_with_policy_taxes(
        &mut self,
        dt_s: f64,
        population: u64,
        employed: u64,
        completed_buildings: u64,
        costs: InfrastructureCosts,
        weights: PolicyTaxWeights,
    ) -> EconomyTick {
        self.tick_with_policy_weights(
            dt_s,
            population,
            employed,
            completed_buildings,
            costs,
            weights,
            PolicyServiceWeight::ONE,
        )
    }

    /// Advance taxes, wages, building upkeep, explicit infrastructure costs,
    /// and loan service by `dt_s` seconds with district policy tax and
    /// service-funding weights.
    ///
    /// `tax_weights` scales resident and business income; `service_weight`
    /// scales only the civic service term of `costs`, leaving utility upkeep
    /// untouched. Both neutral weights execute the legacy arithmetic verbatim,
    /// so a city with no district policies keeps its existing ledger, save
    /// JSON, and checksums.
    #[allow(clippy::too_many_arguments)]
    pub fn tick_with_policy_weights(
        &mut self,
        dt_s: f64,
        population: u64,
        employed: u64,
        completed_buildings: u64,
        costs: InfrastructureCosts,
        tax_weights: PolicyTaxWeights,
        service_weight: PolicyServiceWeight,
    ) -> EconomyTick {
        self.tick_with_policy_weights_condition(
            dt_s,
            population,
            employed,
            completed_buildings,
            costs,
            tax_weights,
            service_weight,
            1.0,
        )
    }

    /// Advance the treasury with district weights and a building-condition
    /// tax factor.
    ///
    /// `condition_factor` scales resident and business tax income only: a
    /// finite `1.0` executes the legacy income expression verbatim, while a
    /// lower factor multiplies the computed income by it (clamped to
    /// `MIN_CONDITION_FACTOR..=1.0`). Non-finite factors fail open to `1.0`,
    /// matching the pristine-condition rule. Wages, upkeep, infrastructure,
    /// and loan service are unchanged, so repairs recover income without
    /// altering the expense ledger.
    #[allow(clippy::too_many_arguments)]
    pub fn tick_with_policy_weights_condition(
        &mut self,
        dt_s: f64,
        population: u64,
        employed: u64,
        completed_buildings: u64,
        costs: InfrastructureCosts,
        tax_weights: PolicyTaxWeights,
        service_weight: PolicyServiceWeight,
        condition_factor: f64,
    ) -> EconomyTick {
        let dt = if dt_s.is_finite() {
            dt_s.clamp(0.0, MAX_ECONOMY_TICK_SECONDS)
        } else {
            0.0
        };
        let days = dt / DAY_SECONDS;
        let mut income = if tax_weights.is_neutral() {
            (population as f64 * self.tax_per_resident_per_day
                + employed as f64 * self.business_tax_per_job_per_day)
                * days
        } else {
            ((population as f64 * self.tax_per_resident_per_day) * tax_weights.resident()
                + (employed as f64 * self.business_tax_per_job_per_day) * tax_weights.business())
                * days
        };
        let condition = normalized_condition_tax_factor(condition_factor);
        if condition < 1.0 {
            income *= condition;
        }
        let infrastructure = if service_weight.is_neutral() {
            costs.total_per_day() * days
        } else {
            (costs.utility_per_day() + costs.service_per_day() * service_weight.value()) * days
        };
        let operating = (employed as f64 * WAGE_PER_WORKER_PER_DAY
            + completed_buildings as f64 * self.upkeep_per_building_per_day)
            * days
            + infrastructure;
        let mut loan_interest = 0.0;
        let mut loan_principal = 0.0;
        for loan in &mut self.loans {
            loan_interest += loan.balance * loan.rate_per_day * days;
            let payment = (loan.payment_per_day * days).min(loan.balance);
            loan.balance -= payment;
            loan_principal += payment;
        }
        self.loans.retain(|loan| loan.balance > 0.000_001);
        let expenses = operating + loan_interest + loan_principal;
        self.balance += income - expenses;
        self.days_elapsed += days;
        self.bankrupt = self.balance <= BANKRUPTCY_THRESHOLD;
        EconomyTick {
            income,
            expenses,
            infrastructure,
            balance: self.balance,
            days_elapsed: self.days_elapsed,
            loan_interest,
            loan_principal,
            debt: self.debt(),
            bankrupt: self.bankrupt,
        }
    }

    /// Infrastructure upkeep per game day at the current rates.
    #[must_use]
    pub fn infrastructure_upkeep_per_day(&self, utility_sites: u64, service_sites: u64) -> f64 {
        utility_sites as f64 * self.utility_upkeep_per_site_per_day
            + service_sites as f64 * self.service_upkeep_per_site_per_day
    }

    /// Build validated infrastructure costs from site counts and configured
    /// per-site rates.
    ///
    /// Counts and the clamped per-site rates can only produce finite,
    /// non-negative totals, so this conversion is infallible.
    #[must_use]
    pub fn infrastructure_costs(
        &self,
        utility_sites: u64,
        service_sites: u64,
    ) -> InfrastructureCosts {
        let utility = utility_sites as f64
            * clamp_infrastructure_upkeep(self.utility_upkeep_per_site_per_day);
        let service = service_sites as f64
            * clamp_infrastructure_upkeep(self.service_upkeep_per_site_per_day);
        InfrastructureCosts::new(utility, service)
            .expect("clamped infrastructure rates and site counts are finite and non-negative")
    }

    /// Net cash flow per game day at current rates.
    ///
    /// This is the legacy path: it charges no utility or civic service upkeep.
    /// Use [`Self::daily_net_with_infrastructure`] to include them.
    #[must_use]
    pub fn daily_net(&self, population: u64, employed: u64, completed_buildings: u64) -> f64 {
        self.daily_net_with_infrastructure(population, employed, completed_buildings, 0, 0)
    }

    /// Net cash flow per game day including utility and civic service upkeep.
    ///
    /// This wrapper charges the configured per-site rates. Callers with the
    /// real catalog totals should use
    /// [`Self::daily_net_with_infrastructure_costs`].
    #[must_use]
    pub fn daily_net_with_infrastructure(
        &self,
        population: u64,
        employed: u64,
        completed_buildings: u64,
        utility_sites: u64,
        service_sites: u64,
    ) -> f64 {
        self.daily_net_with_infrastructure_costs(
            population,
            employed,
            completed_buildings,
            self.infrastructure_costs(utility_sites, service_sites),
        )
    }

    /// Net cash flow per game day including explicit infrastructure costs.
    #[must_use]
    pub fn daily_net_with_infrastructure_costs(
        &self,
        population: u64,
        employed: u64,
        completed_buildings: u64,
        costs: InfrastructureCosts,
    ) -> f64 {
        self.daily_net_with_infrastructure_costs_condition(
            population,
            employed,
            completed_buildings,
            costs,
            1.0,
        )
    }

    /// Net cash flow per game day including explicit infrastructure costs and
    /// a building-condition tax factor.
    ///
    /// The factor scales the resident and business income sides only; `1.0`
    /// returns the legacy value verbatim and non-finite factors fail open.
    #[must_use]
    pub fn daily_net_with_infrastructure_costs_condition(
        &self,
        population: u64,
        employed: u64,
        completed_buildings: u64,
        costs: InfrastructureCosts,
        condition_factor: f64,
    ) -> f64 {
        let mut income = population as f64 * self.tax_per_resident_per_day
            + employed as f64 * self.business_tax_per_job_per_day;
        let condition = normalized_condition_tax_factor(condition_factor);
        if condition < 1.0 {
            income *= condition;
        }
        let expenses = employed as f64 * WAGE_PER_WORKER_PER_DAY
            + completed_buildings as f64 * self.upkeep_per_building_per_day
            + costs.total_per_day()
            + self.loan_interest_per_day()
            + self.loan_payment_per_day();
        income - expenses
    }

    /// Daily resident plus business tax income at current rates, before any
    /// condition factor, for one 30-day month.
    #[must_use]
    pub fn monthly_tax_income(&self, population: u64, employed: u64) -> f64 {
        (population as f64 * self.tax_per_resident_per_day
            + employed as f64 * self.business_tax_per_job_per_day)
            * f64::from(crate::budget::MONTH_DAYS)
    }

    /// Validate a loaded economy record.
    pub fn validate(&self) -> Result<(), EconomyError> {
        if self.format_version != ECONOMY_FORMAT_VERSION {
            return Err(EconomyError::UnsupportedVersion(self.format_version));
        }
        if self.seed > i64::MAX as u64 {
            return Err(EconomyError::Invalid("seed is above i64::MAX"));
        }
        if !self.balance.is_finite() {
            return Err(EconomyError::Invalid("balance is not finite"));
        }
        for (name, value) in [
            ("resident tax", self.tax_per_resident_per_day),
            ("business tax", self.business_tax_per_job_per_day),
            ("upkeep", self.upkeep_per_building_per_day),
        ] {
            if !value.is_finite() || !(0.0..=100.0).contains(&value) {
                return Err(EconomyError::Invalid(name));
            }
        }
        for (name, value) in [
            (
                "utility infrastructure upkeep",
                self.utility_upkeep_per_site_per_day,
            ),
            (
                "service infrastructure upkeep",
                self.service_upkeep_per_site_per_day,
            ),
        ] {
            if !value.is_finite()
                || !(0.0..=MAX_INFRASTRUCTURE_UPKEEP_PER_SITE_PER_DAY).contains(&value)
            {
                return Err(EconomyError::Invalid(name));
            }
        }
        if !self.construction_spent.is_finite() || self.construction_spent < 0.0 {
            return Err(EconomyError::Invalid("construction spending"));
        }
        if !self.days_elapsed.is_finite() || self.days_elapsed < 0.0 {
            return Err(EconomyError::Invalid("elapsed days"));
        }
        for (name, value) in [
            ("settlement tax per day", self.settlement_tax_per_day),
            ("settlement tax collected", self.settlement_tax_collected),
            ("settlement tax pending", self.settlement_tax_pending),
        ] {
            if !value.is_valid() {
                return Err(EconomyError::Invalid(name));
            }
        }
        if self.bankrupt != (self.balance <= BANKRUPTCY_THRESHOLD) {
            return Err(EconomyError::Invalid("bankruptcy flag"));
        }
        if self.loans.len() > MAX_LOANS {
            return Err(EconomyError::TooManyLoans(self.loans.len()));
        }
        for loan in &self.loans {
            if !loan.principal.is_finite() || loan.principal <= 0.0 || loan.principal > MAX_LOAN {
                return Err(EconomyError::Invalid("loan principal is out of range"));
            }
            if !loan.balance.is_finite()
                || loan.balance < 0.0
                || loan.balance > loan.principal + 0.001
            {
                return Err(EconomyError::Invalid("loan balance is out of range"));
            }
            if !loan.rate_per_day.is_finite()
                || !(0.0..=MAX_LOAN_RATE_PER_DAY).contains(&loan.rate_per_day)
            {
                return Err(EconomyError::Invalid("loan rate is out of range"));
            }
            if !loan.payment_per_day.is_finite() || loan.payment_per_day <= 0.0 {
                return Err(EconomyError::Invalid("loan payment is out of range"));
            }
        }
        if self.debt() > MAX_TOTAL_DEBT + 0.001 {
            return Err(EconomyError::Invalid("total debt is out of range"));
        }
        Ok(())
    }

    /// Serialize as pretty JSON.
    pub fn to_json_pretty(&self) -> Result<String, EconomyError> {
        Ok(serde_json::to_string_pretty(self)?)
    }

    /// Parse and validate an economy record.
    pub fn from_json(json: &str) -> Result<Self, EconomyError> {
        let economy: Self = serde_json::from_str(json)?;
        economy.validate()?;
        Ok(economy)
    }

    /// FNV-1a checksum over the compact JSON.
    #[must_use]
    pub fn checksum(&self) -> u64 {
        let json = serde_json::to_vec(self).expect("economy serializes");
        let mut hash = 0xcbf2_9ce4_8422_2325_u64;
        for byte in json {
            hash ^= u64::from(byte);
            hash = hash.wrapping_mul(0x0000_0100_0000_01b3);
        }
        hash
    }
}

fn clamp_rate(value: f64) -> f64 {
    if value.is_finite() {
        value.clamp(0.0, 100.0)
    } else {
        0.0
    }
}

fn clamp_infrastructure_upkeep(value: f64) -> f64 {
    if value.is_finite() {
        value.clamp(0.0, MAX_INFRASTRUCTURE_UPKEEP_PER_SITE_PER_DAY)
    } else {
        0.0
    }
}

/// Normalize a condition tax multiplier: `1.0` is neutral and exact,
/// non-finite values fail open to `1.0`, and finite values clamp to the
/// documented `0.25..=1.0` band.
fn normalized_condition_tax_factor(factor: f64) -> f64 {
    if !factor.is_finite() || factor >= 1.0 {
        1.0
    } else {
        factor.clamp(f64::from(crate::repair::MIN_CONDITION_FACTOR), 1.0)
    }
}

fn default_utility_upkeep_per_site_per_day() -> f64 {
    DEFAULT_UTILITY_UPKEEP_PER_SITE_PER_DAY
}

fn default_service_upkeep_per_site_per_day() -> f64 {
    DEFAULT_SERVICE_UPKEEP_PER_SITE_PER_DAY
}

fn utility_upkeep_is_default(value: &f64) -> bool {
    (*value - DEFAULT_UTILITY_UPKEEP_PER_SITE_PER_DAY).abs() < f64::EPSILON
}

fn service_upkeep_is_default(value: &f64) -> bool {
    (*value - DEFAULT_SERVICE_UPKEEP_PER_SITE_PER_DAY).abs() < f64::EPSILON
}

/// Errors returned by the economy store.
#[derive(Debug)]
pub enum EconomyError {
    /// JSON parse/serialize error.
    Json(serde_json::Error),
    /// Unsupported save version.
    UnsupportedVersion(u16),
    /// A range or state invariant failed.
    Invalid(&'static str),
    /// Too many loans for one treasury.
    TooManyLoans(usize),
}

impl std::fmt::Display for EconomyError {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::Json(error) => write!(formatter, "economy JSON error: {error}"),
            Self::UnsupportedVersion(version) => {
                write!(formatter, "unsupported economy format version {version}")
            }
            Self::Invalid(message) => write!(formatter, "invalid economy: {message}"),
            Self::TooManyLoans(count) => {
                write!(formatter, "economy has {count} loans; limit is {MAX_LOANS}")
            }
        }
    }
}

impl std::error::Error for EconomyError {}

impl From<serde_json::Error> for EconomyError {
    fn from(error: serde_json::Error) -> Self {
        Self::Json(error)
    }
}

fn settlement_tax_surcharge_is_zero(value: &SettlementTaxSurcharge) -> bool {
    value.is_zero()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn new_city_has_the_starting_balance() {
        let economy = Economy::new(2026);
        assert_eq!(economy.balance, STARTING_BALANCE);
        assert!(!economy.bankrupt);
        assert_eq!(economy.days_elapsed, 0.0);
    }

    #[test]
    fn taxes_wages_and_upkeep_change_the_balance() {
        let mut economy = Economy::new(2026);
        let tick = economy.tick(DAY_SECONDS, 100, 80, 20);
        assert!((tick.income - (100.0 * 8.0 + 80.0 * 4.0)).abs() < 0.001);
        assert!((tick.expenses - (80.0 * 20.0 + 20.0 * 5.0)).abs() < 0.001);
        assert!((tick.balance - (STARTING_BALANCE + 1120.0 - 1700.0)).abs() < 0.001);
        assert_eq!(tick.days_elapsed, 1.0);
    }

    #[test]
    fn zero_population_tick_has_zero_income() {
        let mut economy = Economy::new(2026);
        let tick = economy.tick(DAY_SECONDS, 0, 0, 0);
        assert_eq!(tick.income, 0.0);
        assert_eq!(tick.expenses, 0.0);
        assert!(tick.balance.is_finite());
        assert!(tick.days_elapsed.is_finite());
    }

    #[test]
    fn infrastructure_upkeep_changes_the_balance() {
        let mut economy = Economy::new(2026);
        let tick = economy.tick_with_infrastructure(DAY_SECONDS, 100, 80, 20, 10, 5);
        let expected = 10.0 * DEFAULT_UTILITY_UPKEEP_PER_SITE_PER_DAY
            + 5.0 * DEFAULT_SERVICE_UPKEEP_PER_SITE_PER_DAY;
        assert!((tick.infrastructure - expected).abs() < 0.001);
        assert!((tick.expenses - (1700.0 + expected)).abs() < 0.001);
        assert!((tick.balance - (STARTING_BALANCE + 1120.0 - 1700.0 - expected)).abs() < 0.001);
    }

    #[test]
    fn explicit_infrastructure_costs_change_the_balance() {
        let mut economy = Economy::new(2026);
        let costs = InfrastructureCosts::new(386.0, 493.0).expect("costs");
        let tick = economy.tick_with_infrastructure_costs(DAY_SECONDS, 100, 80, 20, costs);
        let expected = 879.0;
        assert!((tick.infrastructure - expected).abs() < 0.001);
        assert!((tick.expenses - (1700.0 + expected)).abs() < 0.001);
        assert!((tick.balance - (STARTING_BALANCE + 1120.0 - 1700.0 - expected)).abs() < 0.001);
        assert!((tick.days_elapsed - 1.0).abs() < 0.001);
    }

    #[test]
    fn empty_infrastructure_costs_charge_nothing() {
        let mut legacy = Economy::new(2026);
        let mut explicit = Economy::new(2026);
        let left = legacy.tick(DAY_SECONDS, 100, 80, 20);
        let right = explicit.tick_with_infrastructure_costs(
            DAY_SECONDS,
            100,
            80,
            20,
            InfrastructureCosts::ZERO,
        );
        assert_eq!(left, right);
        assert_eq!(left.infrastructure, 0.0);
    }

    #[test]
    fn invalid_infrastructure_costs_are_rejected() {
        assert!(InfrastructureCosts::new(-1.0, 0.0).is_err());
        assert!(InfrastructureCosts::new(0.0, -1.0).is_err());
        assert!(InfrastructureCosts::new(f64::NAN, 0.0).is_err());
        assert!(InfrastructureCosts::new(0.0, f64::NAN).is_err());
        assert!(InfrastructureCosts::new(f64::INFINITY, 0.0).is_err());
        assert!(InfrastructureCosts::new(0.0, f64::INFINITY).is_err());
    }

    #[test]
    fn neutral_policy_weights_match_the_legacy_tick() {
        let costs = InfrastructureCosts::new(386.0, 493.0).expect("costs");
        let mut legacy = Economy::new(2026);
        let mut weighted = Economy::new(2026);
        let left = legacy.tick_with_infrastructure_costs(DAY_SECONDS, 100, 80, 20, costs);
        let right =
            weighted.tick_with_policy_taxes(DAY_SECONDS, 100, 80, 20, costs, PolicyTaxWeights::ONE);
        assert_eq!(left, right);
        assert_eq!(PolicyTaxWeights::ONE.resident(), 1.0);
        assert_eq!(PolicyTaxWeights::ONE.business(), 1.0);
        assert!(PolicyTaxWeights::ONE.is_neutral());
        assert_eq!(
            legacy.to_json_pretty().expect("json"),
            weighted.to_json_pretty().expect("json")
        );
        assert_eq!(legacy.checksum(), weighted.checksum());
    }

    #[test]
    fn a_doubled_policy_doubles_tax_income_only() {
        let costs = InfrastructureCosts::new(386.0, 493.0).expect("costs");
        let mut neutral = Economy::new(2026);
        let base =
            neutral.tick_with_policy_taxes(DAY_SECONDS, 100, 80, 20, costs, PolicyTaxWeights::ONE);

        let weights = PolicyTaxWeights::new(2.0, 2.0).expect("weights");
        let mut doubled = Economy::new(2026);
        let tick = doubled.tick_with_policy_taxes(DAY_SECONDS, 100, 80, 20, costs, weights);
        assert!((tick.income - base.income * 2.0).abs() < 0.001);
        assert!((tick.income - 2240.0).abs() < 0.001);
        assert!((tick.expenses - base.expenses).abs() < 0.001);
        assert!((tick.infrastructure - base.infrastructure).abs() < 0.001);
        assert!((tick.balance - (base.balance + base.income)).abs() < 0.001);
        assert!((tick.days_elapsed - base.days_elapsed).abs() < 0.001);
        assert_eq!(tick.bankrupt, base.bankrupt);
    }

    #[test]
    fn invalid_policy_weights_are_rejected() {
        for value in [
            f64::NAN,
            f64::INFINITY,
            f64::NEG_INFINITY,
            MIN_POLICY_TAX_WEIGHT - 0.01,
            MAX_POLICY_TAX_WEIGHT + 0.01,
            -1.0,
            0.0,
        ] {
            assert!(
                PolicyTaxWeights::new(value, 1.0).is_err(),
                "resident weight {value} was accepted"
            );
            assert!(
                PolicyTaxWeights::new(1.0, value).is_err(),
                "business weight {value} was accepted"
            );
        }
        assert!(PolicyTaxWeights::new(0.25, 4.0).is_ok());
        assert!(PolicyTaxWeights::new(0.24, 1.0).is_err());
        assert!(PolicyTaxWeights::new(1.0, 4.01).is_err());
    }

    #[test]
    fn policy_weights_leave_save_data_and_checksum_unchanged() {
        let mut economy = Economy::new(2026);
        economy.tick_with_infrastructure_costs(
            3600.0,
            50,
            40,
            10,
            InfrastructureCosts::new(12.0, 34.0).expect("costs"),
        );
        let json = economy.to_json_pretty().expect("json");
        // Weights are derived data: no policy multiplier is serialized.
        assert!(!json.contains("policy"));
        let decoded = Economy::from_json(&json).expect("decode");
        assert_eq!(
            serde_json::to_string(&decoded).expect("decoded json"),
            serde_json::to_string(&economy).expect("live json")
        );
        assert_eq!(decoded.checksum(), economy.checksum());
    }

    #[test]
    fn neutral_service_weight_matches_the_legacy_tick() {
        let costs = InfrastructureCosts::new(386.0, 493.0).expect("costs");
        let mut legacy = Economy::new(2026);
        let mut weighted = Economy::new(2026);
        let left = legacy.tick_with_infrastructure_costs(DAY_SECONDS, 100, 80, 20, costs);
        let right = weighted.tick_with_policy_weights(
            DAY_SECONDS,
            100,
            80,
            20,
            costs,
            PolicyTaxWeights::ONE,
            PolicyServiceWeight::ONE,
        );
        assert_eq!(left, right);
        assert_eq!(PolicyServiceWeight::ONE.value(), 1.0);
        assert!(PolicyServiceWeight::ONE.is_neutral());
        assert_eq!(
            legacy.to_json_pretty().expect("json"),
            weighted.to_json_pretty().expect("json")
        );
        assert_eq!(legacy.checksum(), weighted.checksum());
    }

    #[test]
    fn half_service_weight_halves_only_the_service_upkeep_term() {
        let costs = InfrastructureCosts::new(386.0, 493.0).expect("costs");
        let mut neutral = Economy::new(2026);
        let base = neutral.tick_with_infrastructure_costs(DAY_SECONDS, 100, 80, 20, costs);

        let service = PolicyServiceWeight::new(0.5).expect("weight");
        let mut halved = Economy::new(2026);
        let tick = halved.tick_with_policy_weights(
            DAY_SECONDS,
            100,
            80,
            20,
            costs,
            PolicyTaxWeights::ONE,
            service,
        );
        assert!((tick.income - base.income).abs() < 0.001);
        assert!((tick.infrastructure - (386.0 + 493.0 * 0.5)).abs() < 0.001);
        assert!((tick.expenses - (base.expenses - 493.0 * 0.5)).abs() < 0.001);
        assert!((tick.balance - (base.balance + 493.0 * 0.5)).abs() < 0.001);
    }

    #[test]
    fn double_service_weight_doubles_only_the_service_upkeep_term() {
        let costs = InfrastructureCosts::new(386.0, 493.0).expect("costs");
        let mut neutral = Economy::new(2026);
        let base = neutral.tick_with_infrastructure_costs(DAY_SECONDS, 100, 80, 20, costs);

        let service = PolicyServiceWeight::new(2.0).expect("weight");
        let mut doubled = Economy::new(2026);
        let tick = doubled.tick_with_policy_weights(
            DAY_SECONDS,
            100,
            80,
            20,
            costs,
            PolicyTaxWeights::ONE,
            service,
        );
        assert!((tick.income - base.income).abs() < 0.001);
        assert!((tick.infrastructure - (386.0 + 493.0 * 2.0)).abs() < 0.001);
        assert!((tick.expenses - (base.expenses + 493.0)).abs() < 0.001);
        assert!((tick.balance - (base.balance - 493.0)).abs() < 0.001);
    }

    #[test]
    fn zero_service_weight_removes_service_upkeep_but_keeps_utility_upkeep() {
        let costs = InfrastructureCosts::new(386.0, 493.0).expect("costs");
        let mut economy = Economy::new(2026);
        let tick = economy.tick_with_policy_weights(
            DAY_SECONDS,
            100,
            80,
            20,
            costs,
            PolicyTaxWeights::ONE,
            PolicyServiceWeight::new(0.0).expect("weight"),
        );
        assert!((tick.infrastructure - 386.0).abs() < 0.001);
        assert!((tick.infrastructure - costs.utility_per_day()).abs() < 0.001);
    }

    #[test]
    fn invalid_policy_service_weights_are_rejected() {
        for value in [
            f64::NAN,
            f64::INFINITY,
            f64::NEG_INFINITY,
            MIN_POLICY_SERVICE_WEIGHT - 0.01,
            MAX_POLICY_SERVICE_WEIGHT + 0.01,
            -1.0,
            3.0,
        ] {
            assert!(
                PolicyServiceWeight::new(value).is_err(),
                "service weight {value} was accepted"
            );
        }
        for value in [
            MIN_POLICY_SERVICE_WEIGHT,
            0.5,
            1.0,
            MAX_POLICY_SERVICE_WEIGHT,
        ] {
            assert!(
                PolicyServiceWeight::new(value).is_ok(),
                "service weight {value} was rejected"
            );
        }
        assert!(PolicyServiceWeight::new(1.0).expect("weight").is_neutral());
        assert!(!PolicyServiceWeight::new(0.5).expect("weight").is_neutral());
    }

    #[test]
    fn service_and_tax_weights_compose_and_are_not_serialized() {
        let costs = InfrastructureCosts::new(386.0, 493.0).expect("costs");
        let mut economy = Economy::new(2026);
        let tick = economy.tick_with_policy_weights(
            DAY_SECONDS,
            100,
            80,
            20,
            costs,
            PolicyTaxWeights::new(2.0, 2.0).expect("tax weights"),
            PolicyServiceWeight::new(0.5).expect("service weight"),
        );
        assert!((tick.income - 2240.0).abs() < 0.001);
        assert!((tick.infrastructure - (386.0 + 493.0 * 0.5)).abs() < 0.001);

        let json = economy.to_json_pretty().expect("json");
        assert!(!json.contains("policy"));
        let decoded = Economy::from_json(&json).expect("decode");
        assert_eq!(decoded.checksum(), economy.checksum());
    }

    #[test]
    fn count_based_infrastructure_matches_explicit_costs() {
        let mut counted = Economy::new(2026);
        let mut explicit = Economy::new(2026);
        let costs = counted.infrastructure_costs(10, 5);
        assert!((costs.total_per_day() - 45.0).abs() < 0.001);
        let left = counted.tick_with_infrastructure(DAY_SECONDS, 100, 80, 20, 10, 5);
        let right = explicit.tick_with_infrastructure_costs(DAY_SECONDS, 100, 80, 20, costs);
        assert_eq!(left, right);
        let count_net = counted.daily_net_with_infrastructure(100, 80, 20, 10, 5);
        let cost_net = counted.daily_net_with_infrastructure_costs(100, 80, 20, costs);
        assert!((count_net - cost_net).abs() < 0.001);
    }

    #[test]
    fn custom_rates_reach_the_count_based_costs() {
        let mut economy = Economy::new(2026);
        economy.set_infrastructure_upkeep(7.0, 11.0);
        let costs = economy.infrastructure_costs(10, 5);
        assert!((costs.utility_per_day() - 70.0).abs() < 0.001);
        assert!((costs.service_per_day() - 55.0).abs() < 0.001);
        assert!((costs.total_per_day() - 125.0).abs() < 0.001);
    }

    #[test]
    fn legacy_tick_ignores_infrastructure() {
        let mut legacy = Economy::new(2026);
        let mut explicit = Economy::new(2026);
        let left = legacy.tick(DAY_SECONDS, 100, 80, 20);
        let right = explicit.tick_with_infrastructure(DAY_SECONDS, 100, 80, 20, 0, 0);
        assert_eq!(left, right);
        assert_eq!(left.infrastructure, 0.0);
    }

    #[test]
    fn old_saves_default_infrastructure_rates() {
        let economy = Economy::new(2026);
        let mut value: serde_json::Value =
            serde_json::from_str(&economy.to_json_pretty().expect("json")).expect("value");
        value
            .as_object_mut()
            .expect("economy")
            .remove("utility_upkeep_per_site_per_day");
        value
            .as_object_mut()
            .expect("economy")
            .remove("service_upkeep_per_site_per_day");
        let decoded = Economy::from_json(&value.to_string()).expect("decode");
        assert_eq!(
            decoded.utility_upkeep_per_site_per_day,
            DEFAULT_UTILITY_UPKEEP_PER_SITE_PER_DAY
        );
        assert_eq!(
            decoded.service_upkeep_per_site_per_day,
            DEFAULT_SERVICE_UPKEEP_PER_SITE_PER_DAY
        );
    }

    #[test]
    fn custom_infrastructure_rates_round_trip() {
        let mut economy = Economy::new(2026);
        economy.set_infrastructure_upkeep(7.0, 11.0);
        let json = economy.to_json_pretty().expect("json");
        let decoded = Economy::from_json(&json).expect("decode");
        assert_eq!(decoded.utility_upkeep_per_site_per_day, 7.0);
        assert_eq!(decoded.service_upkeep_per_site_per_day, 11.0);
    }

    #[test]
    fn tax_rates_are_clamped() {
        let mut economy = Economy::new(2026);
        economy.set_taxes(-5.0, 500.0);
        assert_eq!(economy.tax_per_resident_per_day, 0.0);
        assert_eq!(economy.business_tax_per_job_per_day, 100.0);
    }

    #[test]
    fn bankruptcy_is_flagged() {
        let mut economy = Economy::new(2026);
        economy.balance = BANKRUPTCY_THRESHOLD;
        let tick = economy.tick(0.0, 0, 0, 0);
        assert!(tick.bankrupt);
    }

    #[test]
    fn json_round_trip_and_checksum() {
        let mut economy = Economy::new(2026);
        economy
            .take_loan(40_000.0, DEFAULT_LOAN_RATE_PER_DAY, DEFAULT_LOAN_TERM_DAYS)
            .expect("loan");
        economy.tick(3600.0, 50, 40, 10);
        let json = economy.to_json_pretty().expect("json");
        let decoded = Economy::from_json(&json).expect("decode");
        assert!((decoded.balance - economy.balance).abs() < 0.001);
        assert!((decoded.days_elapsed - economy.days_elapsed).abs() < 0.001);
        assert_eq!(
            decoded.tax_per_resident_per_day,
            economy.tax_per_resident_per_day
        );
        assert_eq!(decoded.bankrupt, economy.bankrupt);
        assert_eq!(decoded.loans.len(), economy.loans.len());
        assert!((decoded.debt() - economy.debt()).abs() < 0.001);
    }

    #[test]
    fn road_charges_only_when_affordable_and_leave_construction_spent_alone() {
        let mut economy = Economy::new(2026);
        assert!(economy.try_charge_road(5_000.0));
        assert!((economy.balance - 95_000.0).abs() < 0.001);
        assert_eq!(economy.construction_spent, 0.0);
        assert!(!economy.try_charge_road(95_001.0));
        assert!((economy.balance - 95_000.0).abs() < 0.001);
        economy.refund_road(5_000.0);
        assert!((economy.balance - 100_000.0).abs() < 0.001);
        assert_eq!(economy.construction_spent, 0.0);
        assert!(!economy.try_charge_road(f64::NAN));
        assert!((economy.balance - 100_000.0).abs() < 0.001);
    }

    #[test]
    fn road_charge_refuses_a_bankrupt_city() {
        let mut economy = Economy::new(2026);
        economy.balance = BANKRUPTCY_THRESHOLD;
        economy.bankrupt = true;
        assert!(!economy.try_charge_road(1.0));
        assert_eq!(economy.balance, BANKRUPTCY_THRESHOLD);
    }

    #[test]
    fn construction_charges_only_when_affordable() {
        let mut economy = Economy::new(2026);
        assert!(economy.try_charge_construction(30_000.0));
        assert!((economy.balance - 70_000.0).abs() < 0.001);
        assert!((economy.construction_spent - 30_000.0).abs() < 0.001);
        assert!(!economy.try_charge_construction(80_000.0));
        assert!((economy.balance - 70_000.0).abs() < 0.001);
        assert!((economy.construction_spent - 30_000.0).abs() < 0.001);
    }

    #[test]
    fn refund_construction_restores_the_charge_and_clamps_spending() {
        let mut economy = Economy::new(2026);
        assert!(economy.try_charge_construction(30_000.0));
        economy.refund_construction(30_000.0);
        assert_eq!(economy.balance, STARTING_BALANCE);
        assert_eq!(economy.construction_spent, 0.0);
        assert!(!economy.bankrupt);

        // Invalid amounts are ignored rather than minting or removing money.
        for amount in [0.0, -1.0, f64::NAN, f64::INFINITY, f64::NEG_INFINITY] {
            economy.refund_construction(amount);
            assert_eq!(economy.balance, STARTING_BALANCE);
            assert_eq!(economy.construction_spent, 0.0);
        }

        // Spending is clamped at zero while the cash still comes back.
        economy.refund_construction(5_000.0);
        assert_eq!(economy.balance, STARTING_BALANCE + 5_000.0);
        assert_eq!(economy.construction_spent, 0.0);

        // The bankruptcy flag is recomputed from the restored balance.
        economy.charge_construction(200_000.0);
        assert!(economy.bankrupt);
        economy.refund_construction(100_000.0);
        assert_eq!(economy.balance, 5_000.0);
        assert!(!economy.bankrupt);
        economy.validate().expect("refunded economy stays valid");
    }

    #[test]
    fn a_loan_adds_cash_and_is_repaid_over_time() {
        let mut economy = Economy::new(2026);
        economy.take_loan(50_000.0, 0.001, 100.0).expect("loan");
        assert!((economy.balance - 150_000.0).abs() < 0.001);
        assert!((economy.debt() - 50_000.0).abs() < 0.001);
        assert!((economy.loan_payment_per_day() - 500.0).abs() < 0.001);
        let tick = economy.tick(DAY_SECONDS, 0, 0, 0);
        assert!((tick.loan_interest - 50.0).abs() < 0.001);
        assert!((tick.loan_principal - 500.0).abs() < 0.001);
        assert!((tick.debt - 49_500.0).abs() < 0.001);
        assert!((tick.balance - 149_450.0).abs() < 0.001);
    }

    #[test]
    fn a_loan_pays_off_and_disappears() {
        let mut economy = Economy::new(2026);
        economy.take_loan(1_000.0, 0.0, 1.0).expect("loan");
        let tick = economy.tick(DAY_SECONDS, 0, 0, 0);
        assert!((tick.loan_principal - 1_000.0).abs() < 0.001);
        assert_eq!(economy.debt(), 0.0);
        assert!(economy.loans.is_empty());
    }

    #[test]
    fn bankrupt_cities_cannot_borrow() {
        let mut economy = Economy::new(2026);
        economy.balance = BANKRUPTCY_THRESHOLD;
        economy.tick(0.0, 0, 0, 0);
        assert!(economy.bankrupt);
        assert!(economy.take_loan(1_000.0, 0.0, 30.0).is_err());
        assert!(!economy.try_charge_construction(1.0));
    }

    #[test]
    fn a_loan_with_an_unrepresentable_payment_is_rejected() {
        let mut economy = Economy::new(2026);
        assert!(economy.take_loan(f64::from_bits(1), 0.0, 365.0).is_err());
        assert!(economy.loans.is_empty());
    }

    #[test]
    fn total_debt_is_limited() {
        let mut economy = Economy::new(2026);
        economy.take_loan(MAX_LOAN, 0.0, 365.0).expect("first loan");
        economy
            .take_loan(MAX_LOAN, 0.0, 365.0)
            .expect("second loan");
        assert!(economy.take_loan(1.0, 0.0, 365.0).is_err());
    }

    #[test]
    fn daily_net_includes_loan_service() {
        let mut economy = Economy::new(2026);
        economy.take_loan(50_000.0, 0.001, 100.0).expect("loan");
        let net = economy.daily_net(100, 80, 20);
        assert!((net - (1120.0 - 1700.0 - 50.0 - 500.0)).abs() < 0.001);
    }

    #[test]
    fn repaying_a_loan_in_full_removes_it_and_stops_next_tick_service() {
        let mut economy = Economy::new(2026);
        economy.take_loan(50_000.0, 0.001, 100.0).expect("loan");
        let before = economy.balance;
        let result = economy.repay_loan(0, 50_000.0).expect("repay");
        assert!((result.charged - 50_000.0).abs() < 0.001);
        assert_eq!(result.remaining_principal, 0.0);
        assert!(result.paid_off);
        assert_eq!(result.loan_count, 0);
        assert!((result.balance - (before - 50_000.0)).abs() < 0.001);
        assert_eq!(result.debt, 0.0);
        assert!(economy.loans.is_empty());
        assert_eq!(economy.debt(), 0.0);
        let tick = economy.tick(DAY_SECONDS, 0, 0, 0);
        assert_eq!(tick.loan_interest, 0.0);
        assert_eq!(tick.loan_principal, 0.0);
        assert_eq!(tick.balance, economy.balance);
        economy.validate().expect("valid after payoff");
    }

    #[test]
    fn partial_repayment_reduces_principal_and_keeps_the_loan_active() {
        let mut economy = Economy::new(2026);
        economy.take_loan(50_000.0, 0.001, 100.0).expect("loan");
        let before = economy.balance;
        let result = economy.repay_loan(0, 20_000.0).expect("repay");
        assert!((result.charged - 20_000.0).abs() < 0.001);
        assert!((result.remaining_principal - 30_000.0).abs() < 0.001);
        assert!(!result.paid_off);
        assert_eq!(result.loan_count, 1);
        assert!((result.debt - 30_000.0).abs() < 0.001);
        assert!((economy.balance - (before - 20_000.0)).abs() < 0.001);
        assert_eq!(economy.loans.len(), 1);
        assert!((economy.loans[0].balance - 30_000.0).abs() < 0.001);
        assert!((economy.loans[0].payment_per_day - 500.0).abs() < 0.001);
        let tick = economy.tick(DAY_SECONDS, 0, 0, 0);
        assert!((tick.loan_principal - 500.0).abs() < 0.001);
        assert!((tick.loan_interest - 30.0).abs() < 0.001);
        assert!((economy.loans[0].balance - 29_500.0).abs() < 0.001);
        economy.validate().expect("valid after partial repay");
    }

    #[test]
    fn overpayment_is_capped_at_the_outstanding_principal() {
        let mut economy = Economy::new(2026);
        economy.take_loan(10_000.0, 0.001, 100.0).expect("loan");
        economy.repay_loan(0, 4_000.0).expect("partial");
        let before = economy.balance;
        let result = economy.repay_loan(0, 99_000.0).expect("payoff");
        assert!((result.charged - 6_000.0).abs() < 0.001);
        assert_eq!(result.remaining_principal, 0.0);
        assert!(result.paid_off);
        assert_eq!(result.loan_count, 0);
        assert_eq!(result.debt, 0.0);
        assert!((economy.balance - (before - 6_000.0)).abs() < 0.001);
        assert!(economy.loans.is_empty());
    }

    #[test]
    fn repayment_refusals_leave_the_treasury_and_loans_untouched() {
        let mut economy = Economy::new(2026);
        // No active loan, including an out-of-range index.
        for index in [0, 1] {
            let error = economy.repay_loan(index, 100.0).expect_err("no loan");
            assert_eq!(error.code(), "no_active_loan");
            assert_eq!(economy.balance, STARTING_BALANCE);
        }
        economy.take_loan(50_000.0, 0.001, 100.0).expect("loan");
        let checksum = economy.checksum();
        let balance = economy.balance;
        for amount in [0.0, -1.0, f64::NAN, f64::INFINITY, f64::NEG_INFINITY] {
            let error = economy.repay_loan(0, amount).expect_err("invalid amount");
            assert_eq!(error.code(), "invalid_amount");
            assert_eq!(economy.balance, balance);
            assert_eq!(economy.loans[0].balance, 50_000.0);
            assert_eq!(economy.checksum(), checksum);
        }
        let error = economy.repay_loan(1, 100.0).expect_err("out of range");
        assert_eq!(error.code(), "no_active_loan");
        economy.balance = 10_000.0;
        let poor_checksum = economy.checksum();
        let error = economy.repay_loan(0, 50_000.0).expect_err("insufficient");
        assert_eq!(error.code(), "insufficient_funds");
        assert_eq!(economy.balance, 10_000.0);
        assert_eq!(economy.loans[0].balance, 50_000.0);
        assert_eq!(economy.checksum(), poor_checksum);
        economy.balance = BANKRUPTCY_THRESHOLD;
        economy.bankrupt = true;
        let bankrupt_checksum = economy.checksum();
        let error = economy.repay_loan(0, 1.0).expect_err("bankrupt");
        assert_eq!(error.code(), "bankrupt");
        assert_eq!(economy.loans[0].balance, 50_000.0);
        assert_eq!(economy.checksum(), bankrupt_checksum);
    }

    #[test]
    fn repayment_is_deterministic_and_keeps_the_save_shape() {
        let mut first = Economy::new(2026);
        let mut second = Economy::new(2026);
        for economy in [&mut first, &mut second] {
            economy.take_loan(50_000.0, 0.001, 100.0).expect("loan");
            economy.take_loan(25_000.0, 0.0005, 200.0).expect("loan");
            economy.repay_loan(0, 12_345.0).expect("partial");
            economy.repay_loan(1, 25_000.0).expect("payoff");
        }
        assert_eq!(first.checksum(), second.checksum());
        assert_eq!(
            first.to_json_pretty().expect("json"),
            second.to_json_pretty().expect("json")
        );
        let json = first.to_json_pretty().expect("json");
        let decoded = Economy::from_json(&json).expect("decode");
        assert_eq!(decoded.checksum(), first.checksum());
        assert_eq!(decoded.loans.len(), 1);
        assert!((decoded.loans[0].balance - 37_655.0).abs() < 0.001);
        assert!(!json.contains("remaining_principal"));
        assert!(!json.contains("paid_off"));
    }

    #[test]
    fn old_economy_saves_load_without_loans() {
        let economy = Economy::new(2026);
        let mut value: serde_json::Value =
            serde_json::from_str(&economy.to_json_pretty().expect("json")).expect("value");
        value.as_object_mut().expect("object").remove("loans");
        let decoded = Economy::from_json(&value.to_string()).expect("decode");
        assert!(decoded.loans.is_empty());
        assert_eq!(decoded.debt(), 0.0);
    }

    #[test]
    fn invalid_economy_is_rejected() {
        let mut economy = Economy::new(2026);
        economy.balance = f64::NAN;
        assert!(economy.validate().is_err());
    }

    #[test]
    fn a_seed_above_the_json_safe_range_is_rejected() {
        let mut economy = Economy::new(i64::MAX as u64);
        assert!(economy.validate().is_ok());
        economy.seed = i64::MAX as u64 + 1;
        assert!(matches!(
            economy.validate(),
            Err(EconomyError::Invalid("seed is above i64::MAX"))
        ));
    }

    #[test]
    fn fresh_economy_collects_no_settlement_tax_and_omits_the_fields() {
        let mut economy = Economy::new(2026);
        economy
            .set_settlement_tax_per_day(0.0)
            .expect("zero is a valid neutral rate");
        let before = economy.days_elapsed;
        economy.tick(DAY_SECONDS, 0, 0, 0);

        assert_eq!(economy.collect_settlement_tax(before), 0.0);
        assert_eq!(economy.settlement_tax_collected(), 0.0);
        assert_eq!(economy.settlement_tax_pending(), 0.0);
        assert_eq!(economy.balance, STARTING_BALANCE);

        let json = economy.to_json_pretty().expect("json");
        for key in [
            "settlement_tax_per_day",
            "settlement_tax_collected",
            "settlement_tax_pending",
        ] {
            assert!(
                !json.contains(key),
                "{key} must be omitted from a neutral save: {json}"
            );
        }
    }

    #[test]
    fn one_whole_day_credits_the_daily_settlement_tax_exactly() {
        let mut economy = Economy::new(2026);
        economy
            .set_settlement_tax_per_day(100.0)
            .expect("valid amount");
        let before = economy.days_elapsed;
        economy.tick(DAY_SECONDS, 0, 0, 0);

        assert_eq!(economy.collect_settlement_tax(before), 100.0);
        assert_eq!(economy.settlement_tax_collected(), 100.0);
        assert_eq!(economy.settlement_tax_pending(), 0.0);
        assert_eq!(economy.balance, STARTING_BALANCE + 100.0);
    }

    #[test]
    fn fractional_settlement_tax_carries_across_days_without_rounding_drift() {
        let mut economy = Economy::new(2026);
        economy
            .set_settlement_tax_per_day(10.5)
            .expect("valid amount");

        // 10.5/day promotes 10, then 11 (10.5 + carried 0.5), then 10.
        let expected_days = [10.0, 11.0, 10.0];
        let mut credited = 0.0;
        for expected in expected_days {
            let before = economy.days_elapsed;
            economy.tick(DAY_SECONDS, 0, 0, 0);
            let day = economy.collect_settlement_tax(before);
            assert!((day - expected).abs() < 1e-9, "day credited {day}");
            credited += day;
        }

        assert!((credited - 31.0).abs() < 1e-9);
        assert_eq!(economy.settlement_tax_collected(), 31.0);
        assert!((economy.settlement_tax_pending() - 0.5).abs() < 1e-9);
        assert!((economy.balance - (STARTING_BALANCE + 31.0)).abs() < 1e-9);
    }

    #[test]
    fn a_mid_day_rate_change_splits_the_day() {
        let mut economy = Economy::new(2026);
        let half_day = DAY_SECONDS / 2.0;
        economy
            .set_settlement_tax_per_day(12.0)
            .expect("valid amount");

        let before = economy.days_elapsed;
        economy.tick(half_day, 0, 0, 0);
        assert_eq!(economy.collect_settlement_tax(before), 0.0);
        assert!((economy.settlement_tax_pending() - 6.0).abs() < 1e-9);

        // The second half of the same game day is priced at the new rate.
        let before = economy.days_elapsed;
        economy
            .set_settlement_tax_per_day(24.0)
            .expect("valid amount");
        economy.tick(half_day, 0, 0, 0);

        assert_eq!(economy.collect_settlement_tax(before), 18.0);
        assert_eq!(economy.settlement_tax_collected(), 18.0);
        assert_eq!(economy.settlement_tax_pending(), 0.0);
        assert_eq!(economy.balance, STARTING_BALANCE + 18.0);
    }

    #[test]
    fn a_paused_watermark_collects_nothing_and_keeps_pending() {
        let mut economy = Economy::new(2026);
        economy
            .set_settlement_tax_per_day(10.0)
            .expect("valid amount");
        economy.tick(DAY_SECONDS / 2.0, 0, 0, 0);

        // The half-day tick accrues 5, but no day boundary is crossed yet.
        assert_eq!(economy.collect_settlement_tax(0.0), 0.0);
        assert!((economy.settlement_tax_pending() - 5.0).abs() < 1e-9);

        // Re-collecting at the same watermark is a no-op, not double accrual.
        let before = economy.days_elapsed;
        let pending = economy.settlement_tax_pending();
        let balance = economy.balance;
        let collected = economy.settlement_tax_collected();
        assert_eq!(economy.collect_settlement_tax(before), 0.0);
        assert_eq!(economy.settlement_tax_pending(), pending);
        assert_eq!(economy.balance, balance);
        assert_eq!(economy.settlement_tax_collected(), collected);
    }

    #[test]
    fn dormant_catch_up_applies_the_stored_rate_for_every_day() {
        let mut economy = Economy::new(2026);
        economy
            .set_settlement_tax_per_day(2.5)
            .expect("valid amount");

        // Thirty simulated days pass with no collection, as in a dormant city.
        for _ in 0..30 {
            economy.tick(DAY_SECONDS, 0, 0, 0);
        }
        assert_eq!(economy.settlement_tax_collected(), 0.0);

        assert_eq!(economy.collect_settlement_tax(0.0), 75.0);
        assert_eq!(economy.settlement_tax_collected(), 75.0);
        assert_eq!(economy.settlement_tax_pending(), 0.0);
        assert_eq!(economy.balance, STARTING_BALANCE + 75.0);
    }

    #[test]
    fn legacy_settlement_tax_json_round_trips_byte_identically() {
        // A pre-accrual economy save: no settlement-tax keys at all.
        const LEGACY: &str = r#"{
  "format_version": 1,
  "seed": 2026,
  "balance": 100000.0,
  "tax_per_resident_per_day": 8.0,
  "business_tax_per_job_per_day": 4.0,
  "upkeep_per_building_per_day": 5.0,
  "construction_spent": 0.0,
  "days_elapsed": 0.0,
  "bankrupt": false,
  "loans": []
}"#;

        let decoded = Economy::from_json(LEGACY).expect("legacy decode");
        assert_eq!(decoded.settlement_tax_per_day(), 0.0);
        assert_eq!(decoded.settlement_tax_collected(), 0.0);
        assert_eq!(decoded.settlement_tax_pending(), 0.0);

        // Neutral fields are omitted again, so the save is byte-identical and
        // the checksum pin does not move.
        assert_eq!(decoded.to_json_pretty().expect("json"), LEGACY);
        assert_eq!(decoded.checksum(), 17_489_713_273_232_412_102);
        assert_eq!(decoded.checksum(), Economy::new(2026).checksum());
    }

    #[test]
    fn negative_or_non_finite_settlement_tax_fields_are_rejected() {
        // The setter rejects bad caller input and leaves the ledger untouched.
        for amount in [-0.5, f64::NAN, f64::INFINITY, f64::NEG_INFINITY] {
            let mut economy = Economy::new(2026);
            assert!(economy.set_settlement_tax_per_day(amount).is_err());
            assert_eq!(economy.settlement_tax_per_day(), 0.0);
        }

        // A corrupt loaded save is rejected by `validate`.
        let mut economy = Economy::new(2026);
        economy.settlement_tax_per_day = SettlementTaxSurcharge(-1.0);
        assert!(matches!(
            economy.validate(),
            Err(EconomyError::Invalid("settlement tax per day"))
        ));

        let mut economy = Economy::new(2026);
        economy.settlement_tax_collected = SettlementTaxSurcharge(f64::NAN);
        assert!(matches!(
            economy.validate(),
            Err(EconomyError::Invalid("settlement tax collected"))
        ));

        let mut economy = Economy::new(2026);
        economy.settlement_tax_pending = SettlementTaxSurcharge(f64::INFINITY);
        assert!(matches!(
            economy.validate(),
            Err(EconomyError::Invalid("settlement tax pending"))
        ));

        // The same rejection applies through the parsing entry point.
        let mut value: serde_json::Value =
            serde_json::from_str(&Economy::new(2026).to_json_pretty().expect("json"))
                .expect("value");
        value["settlement_tax_per_day"] = serde_json::json!(-1.0);
        assert!(matches!(
            Economy::from_json(&value.to_string()),
            Err(EconomyError::Invalid("settlement tax per day"))
        ));
    }

    #[test]
    fn grant_funds_credits_once_and_rejects_invalid_amounts() {
        let mut economy = Economy::new(2026);
        economy.grant_funds(500.0);
        assert_eq!(economy.balance, STARTING_BALANCE + 500.0);
        assert!(!economy.bankrupt);

        economy.balance = 0.0;
        economy.bankrupt = true;
        economy.grant_funds(10.0);
        assert_eq!(economy.balance, 10.0);
        assert!(!economy.bankrupt);

        economy.grant_funds(0.0);
        economy.grant_funds(-5.0);
        economy.grant_funds(f64::NAN);
        economy.grant_funds(f64::INFINITY);
        assert_eq!(economy.balance, 10.0);
    }

    #[test]
    fn neutral_condition_factor_matches_the_legacy_tick_and_daily_net() {
        let costs = InfrastructureCosts::new(386.0, 493.0).expect("costs");
        let mut legacy = Economy::new(2026);
        let mut conditioned = Economy::new(2026);
        let left = legacy.tick_with_policy_weights(
            DAY_SECONDS,
            100,
            80,
            20,
            costs,
            PolicyTaxWeights::ONE,
            PolicyServiceWeight::ONE,
        );
        let right = conditioned.tick_with_policy_weights_condition(
            DAY_SECONDS,
            100,
            80,
            20,
            costs,
            PolicyTaxWeights::ONE,
            PolicyServiceWeight::ONE,
            1.0,
        );
        assert_eq!(left, right);
        assert_eq!(legacy.checksum(), conditioned.checksum());
        assert_eq!(
            legacy.daily_net_with_infrastructure_costs(100, 80, 20, costs),
            legacy.daily_net_with_infrastructure_costs_condition(100, 80, 20, costs, 1.0)
        );
        assert_eq!(
            legacy.daily_net_with_infrastructure_costs(100, 80, 20, costs),
            legacy.daily_net_with_infrastructure_costs_condition(100, 80, 20, costs, f64::NAN)
        );
    }

    #[test]
    fn condition_factor_scales_income_but_not_expenses() {
        let costs = InfrastructureCosts::new(386.0, 493.0).expect("costs");
        let mut base = Economy::new(2026);
        let neutral = base.tick_with_policy_weights(
            DAY_SECONDS,
            100,
            80,
            20,
            costs,
            PolicyTaxWeights::ONE,
            PolicyServiceWeight::ONE,
        );
        let mut worn = Economy::new(2026);
        let damaged = worn.tick_with_policy_weights_condition(
            DAY_SECONDS,
            100,
            80,
            20,
            costs,
            PolicyTaxWeights::ONE,
            PolicyServiceWeight::ONE,
            0.625,
        );
        assert!((damaged.income - neutral.income * 0.625).abs() < 1e-6);
        assert!((damaged.expenses - neutral.expenses).abs() < 1e-6);
        assert!((damaged.balance - (neutral.balance - neutral.income * 0.375)).abs() < 1e-6);
        // Out-of-band finite values clamp to the quarter floor; NaN fails open.
        let mut floor = Economy::new(2026);
        let floored = floor.tick_with_policy_weights_condition(
            DAY_SECONDS,
            100,
            80,
            20,
            costs,
            PolicyTaxWeights::ONE,
            PolicyServiceWeight::ONE,
            0.0,
        );
        assert!((floored.income - neutral.income * 0.25).abs() < 1e-6);
        let mut nan = Economy::new(2026);
        let full = nan.tick_with_policy_weights_condition(
            DAY_SECONDS,
            100,
            80,
            20,
            costs,
            PolicyTaxWeights::ONE,
            PolicyServiceWeight::ONE,
            f64::NAN,
        );
        assert_eq!(full.income, neutral.income);
        let daily_base = base.daily_net_with_infrastructure_costs(100, 80, 20, costs);
        let daily_worn =
            base.daily_net_with_infrastructure_costs_condition(100, 80, 20, costs, 0.625);
        let daily_income =
            100.0 * base.tax_per_resident_per_day + 80.0 * base.business_tax_per_job_per_day;
        assert!((daily_base - daily_worn - 0.375 * daily_income).abs() < 1e-6);
        assert_eq!(
            base.monthly_tax_income(100, 80),
            daily_income * f64::from(crate::budget::MONTH_DAYS)
        );
    }
}
