---
title: Treasury, Loans, and Construction
project: Townsmith
status: active
updated: 2026-12-31
tags:
  - townsmith
  - phase-3
  - economy
  - treasury
  - loans
---

# 53 — Treasury, Loans, and Construction

> [!info] What this note is
> Phase 3.6 completes the first economy loop: construction spends real money, loans bridge a cash gap, bankruptcy blocks new spending, and taxes can pull a city back. It is still a city-level ledger, not household finance.

> [!note] Settlement tax is collected (D-039 accepted)
> `Settlement.tax_rate` round-trips, has a dashboard control, persists accrual in `Economy` (#575), and is collected by the server (#582) and bridge (#597) economy ticks. [[81 - Settlement Tax Composition]] defines the per-location surcharge rule, cap, rounding, and collection watermark; D-039 is **Accepted** (2026-11-30) and Q-121/Q-122 are answered Option A each. District weights (D-030) and service funding (D-031) remain Proposed.

## 1. Scope

In:

- `core_city::economy::Economy` with balance, tax rates, upkeep, construction spending, loans, elapsed days, and bankruptcy.
- Construction draw-down: placement charges the Survey installment and each later phase boundary charges the rest (D-028).
- Affordability and bankruptcy gates: no new placement when the city cannot pay, and no new borrowing when bankrupt.
- Fixed-rate loans with daily interest and scheduled principal repayment.
- Tax policy changes as the recovery lever; default, low, and high presets in the shell.
- Persistence in the world JSON, old saves load with no debt.
- HUD, controls, smoke checks, and a 30-day recovery scenario in the runner.

Out:

- Construction is billed per phase; refunds, cancellation accounting, and asset sales remain out.
- Bonds, grants, trade, subsidies, or a credit market.
- Service funding by building type or district budgets.
- Household rent, food cost, net income, or private spending.
- Bankruptcy consequences beyond blocking new placements and loans: no liquidation, takeover, or forced asset sale.
- Loan defaults, variable rates, or renegotiation.

## 2. Defaults

| Value | Default |
|---|---:|
| Starting balance | 100,000 |
| Resident tax | 8 / resident / day |
| Business tax | 4 / employed job / day |
| Building upkeep | 5 / completed building / day |
| Utility upkeep | 2 / utility site / day |
| Service upkeep | 5 / civic-service site / day |
| Wage | 20 / worker / day (from [[51 - Jobs and Wages]]) |
| Bankruptcy threshold | −50,000 |
| Loan rate | 0.05% / day |
| Loan term | 365 days |
| Loan amount | 50,000 in the shell; 50,000–250,000 in the runner |
| Maximum debt | 500,000 |
| Maximum loans | 8 |

A new city starts at 100,000. Tax rates can be set from 0 to 100; invalid input is clamped. A loan's principal is fixed at signing, with simple daily interest and equal principal payments.

## 3. Tick

For `dt` seconds:

```text
days = dt / 86,400
income = (population × resident_tax + employed × business_tax) × days
operating = (employed × 20 + completed_buildings × upkeep
             + utility_sites × 2 + service_sites × 5) × days
loan_interest = Σ(outstanding_balance × rate_per_day) × days
loan_principal = Σ(min(payment_per_day, outstanding_balance) × days)
expenses = operating + loan_interest + loan_principal
balance += income − expenses
days_elapsed += days
bankrupt = balance <= −50,000
```

> [!info] District tax multipliers (D-030, Proposed)
> `economy_tick` may scale the two income terms by `PolicyTaxWeights { resident, business }`. The bridge weights residents by the policy at their home centre and staffed jobs by the policy at their workplace centre, then passes the weighted means into `Economy::tick_with_policy_taxes`. Neutral weights (no registry, no covering policy, foreign seed, non-finite, or zero denominator) run the legacy arithmetic verbatim, so default checksums and save JSON do not move.

> [!info] District service funding (D-031, Proposed)
> `economy_tick` may scale **only** the civic service term of `InfrastructureCosts` by `PolicyServiceWeight`. The bridge averages the district `service_funding` value over completed service sites (the policy at each site centre, smallest id, `1.0` outside every circle), then passes the mean into `Economy::tick_with_policy_weights`. Utility upkeep is never scaled. Neutral weights (no registry, no covering site, foreign seed, non-finite, or zero completed sites) run the legacy arithmetic verbatim. Funding changes billed upkeep, not service coverage or output.

Each loan's balance falls by its principal payment; interest is paid from the treasury and does not capitalize. A paid-off loan is removed.

`tick()` keeps the legacy zero-infrastructure path so pinned city-loop checksums stay unchanged. The Industrial and Modern probes call `tick_with_infrastructure(...)`, which includes utility/service site upkeep and reports it as `infrastructure` in `EconomyTick`. `daily_net_with_infrastructure` includes the same cost. The bridge `economy_tick` reads each store's real `total_upkeep_per_day()` (per-kind utilities, per-kind/tier services), builds `InfrastructureCosts`, resolves the district tax and service-funding weights, and calls `tick_with_policy_weights`; `economy_state` exposes `infrastructure_per_day`, `utility_sites`, `service_sites`, `utility_upkeep`, and `service_upkeep`. The tick payload also reports `policy_tax_multiplier_resident`, `policy_tax_multiplier_business`, and `policy_service_funding_weight`; every weight is neutral on a policy-less world. The scene HUD therefore reflects the charged per-kind cost.

## 4. Construction

`world_place_blueprint` now:

1. checks the existing treasury, or the 100,000 starting balance when none exists;
2. rejects a bankrupt city (`bankrupt`);
3. rejects a placement the balance cannot cover (`insufficient_funds`);
4. places the building and creates its construction site;
5. opens the treasury if needed, charges the first installment (3% Survey) of the blueprint `material_cost`, and records it in `construction_spent`.

A rejected placement does not open a treasury, so a failed first placement cannot pin the world to that seed. If the charge races with another spend, the placement and site are rolled back and the call returns `insufficient_funds`.

The acceptance house costs **38,028.80**; its first installment is **1,140.86**, so placing it leaves **98,859.14** before operating costs. Later phase boundaries charge the remaining installments (D-028).

A removed building does not refund construction spending. Clearing all placements keeps the treasury and debt, because the city's money is independent of its buildings.

Utility and civic sites also charge their catalog construction cost when added through `utility_add_site`/`service_add_site`. With no open treasury, the bridge opens a seed treasury at the 100,000 starting balance (the same policy as `world_place_blueprint`), checks affordability, and charges the initial installment; the call reports `charged=true` with the paid amount in `cost_paid`. An unaffordable or bankrupt treasury returns `insufficient_funds` and leaves no site. A failed add or charge rolls back a treasury opened by that call, so a rejected infrastructure add leaves no treasury and cannot pin the world to that seed; a pre-existing treasury is never removed. Re-adding a site charges the amount still due; removal does not refund.

### 4.1 Server ledger

The authoritative server now charges the same first D-028 installment through its own treasury. `place_blueprint` computes the installment with the shared `core_city::construction::first_construction_payment`, checks `Economy::can_afford` against the server balance, adds the priced construction site, and settles the charge with the shared `settle_first_installment` (`try_charge_construction` then `ConstructionSite::mark_paid`, refunding if the site rejects). A rejected affordability check returns `PLACEMENT_INSUFFICIENT_FUNDS`; a settlement failure rolls the placement and site back and restores the treasury. The server does not recompute material cost from the slice price table: it uses the package's stored `stats.material_cost`, so a package written with a zero cost is placed for zero.

The server world checksum covers the placement and construction stores only when they exist. A server that never places a blueprint keeps the pre-D-032 checksum and save bytes; after a placement the record stores `tsbp:blake3:<hex>` in its `blueprint_path` field, so the placement checksum and the `SERVER_PLACEMENT` marker are root-independent: two servers with identical package bytes and state match even under different library roots. See [[42 - World Placement Bridge]] §2.1.

## 5. Loans

`Economy::take_loan(amount, rate_per_day, term_days)`:

- rejects a bankrupt city;
- limits principal to 250,000 per loan and 500,000 total debt;
- limits the rate to 0..=1% per day and the term to 1..=3,650 days;
- adds the principal to cash immediately;
- sets `payment_per_day = amount / term_days`.

The bridge exposes `economy_borrow(seed, amount)` with the default rate and term. The shell borrows **50,000** per press.

### 5.1 Early repayment

`Economy::repay_loan(loan_index, amount)` repays one active loan early from the treasury with these exact rules:

- `amount` must be finite and strictly positive; zero, negative, `NaN`, and infinities refuse with `invalid_amount`.
- `loan_index` is the loan's position in the persisted `loans` vector; a missing index, an already-paid loan, or a closed bridge treasury refuses with `no_active_loan` without creating a ledger.
- A bankrupt city refuses with `bankrupt`; a balance below the capped charge refuses with `insufficient_funds`. Every refusal leaves the treasury, loans, and checksum untouched.
- The charge is capped at the loan's outstanding principal: `charged = min(amount, balance)`. There is no early-repayment penalty or accrued-interest charge. A partial payment reduces `balance` and keeps the loan active with the same scheduled `payment_per_day`; an overpayment pays off the loan and charges only the remaining principal.
- A paid-off loan is removed immediately, so the next `tick` charges no interest or principal for it. There is no change to the persisted `Loan` shape (`principal`, `balance`, `rate_per_day`, `payment_per_day`), and pristine or no-loan saves remain byte-identical.

The bridge adds `economy_repay_loan(seed, index, amount)` and returns the full `economy_state()` payload plus `repaid_index`, `charged`, `remaining_principal`, and `paid_off`. `economy_state()` now also carries an additive `loans` array (empty when closed): each entry has `index`, `principal`, `balance`, `rate_per_day`, `payment_per_day`, `interest_per_day`, `next_payment`, `remaining_days`, `projected_interest`, `total_remaining`, and `payoff_day`. These projections are read-only presentation values, never ledger postings: `remaining_days = balance / payment_per_day`; `n = ceil(remaining_days)`; `projected_interest = rate_per_day × (n × balance − payment_per_day × n × (n − 1) / 2)`; `total_remaining = balance + projected_interest`; `next_payment = balance × rate_per_day + min(payment_per_day, balance)`; and `payoff_day = ceil(days_elapsed + remaining_days)`.

The F1 **Loans & debt** section reads that same payload, lists each active loan or the localized `No active loans.` / unavailable state, and opens a Cancel-default inline confirmation naming the exact charge and resulting treasury/remaining principal before calling `economy_repay_loan` once. The confirmation also exposes a focusable numeric amount field defaulting to the full remaining principal and localized minus/plus step buttons (`1,000`), with a live quote that updates for partial amounts. Input is validated deterministically (finite, positive, within remaining principal; locale-aware comma/dot parsing) and bridge errors stay authoritative; invalid or refused amounts leave placements, treasury, loans, checksums, and save bytes unchanged, keep the confirmation open with a localized error, and never call the bridge for local validation failures. Cancel discards the edit and restores the full default and Repay focus; a confirmed partial amount passes the chosen value to the bridge, reduces principal while keeping the loan active, and round-trips through the existing save shape. Headless contracts are `DEBT_PANEL status=ok checks=<n> rows=1 repay=1 partial=1 payoff=1 confirm=1 cancel=1 funds=1 empty=1 readonly=1 pad=1 i18n=1` and `LOAN_PARTIAL status=ok checks=<n> partial=1 default=1 refuse=1 persist=1 pad=1 i18n=1` (`scripts/smoke_debt_panel.sh`; docs/100 B-100, docs/57 §5.14).

### 5.2 Custom borrowing

`economy_state()` additively exposes the read-only financing terms and limits the shell quotes with: `loan_rate_per_day` (0.0005), `loan_term_days` (365), `max_loan` (250,000), `max_total_debt` (500,000), and `max_loans` (8). These are presentation fields only: no save key, checksum, or existing payload field changes, and closed treasuries still report `can_borrow=false`. `economy_borrow(seed, amount)` keeps its default rate/term and handler math; refusals now carry specific stable codes additively (`invalid_amount`, `too_many_loans`, `max_debt`, `bankrupt`, with `loan_rejected` as the fallback).

When borrowing is allowed, the F1 **Loans & debt** section shows a focusable **Borrow** action after the active loan rows; when blocked (bankrupt, 8 active loans, total debt limit/remaining room exhausted) it shows a disabled action with the localized reason, and the Sections index stays truthful. **Borrow** opens a Cancel-first inline form with a locale-aware numeric LineEdit defaulting to `min(50,000, available room)`, localized minus/plus step buttons (`1,000`), deterministic bounds validation (finite, positive, at most the per-loan limit and remaining debt room; locale comma/dot parsing), and a live quote of rate, term, interest/day, payment/day, projected interest, total repayment, per-loan/available limits, and treasury before → after using the authoritative payload fields. Confirm emits `borrow_requested(amount)` once; the world calls `core.economy_borrow(SEED, amount)` once. Success closes the form, refreshes economy/treasury/loans/dashboard/HUD, announces through the existing toast/history/live region, and focuses Borrow or the first loan row safely. Local validation failures never call the bridge; bridge refusals keep the form open with the localized reason plus authoritative error code and restore focus without mutating placements, treasury, loans, checksums, or save bytes. Cancel, Esc, B, pad B, and photo mode dismiss/cancel without mutation; Reduced motion reveals instantly. The headless contract is `LOAN_BORROW status=ok checks=<n> borrow=1 amount=1 quote=1 cancel=1 confirm=1 refuse=1 focus=1 pad=1 i18n=1 readonly=1` plus `LOAN_BORROW_SMOKE status=ok` (`scripts/smoke_loan_borrow.sh`; docs/57 §5.14, docs/101).

## 6. Bankruptcy and recovery

`bankrupt` is true when the balance is at or below **−50,000**.

Consequences:

- new construction placements are rejected;
- new loans are rejected.

There is no liquidation or forced sale. The player recovers by raising taxes, waiting for tax income, or both. The shell's `T` key cycles low (4/2), standard (8/4), and high (20/8) resident/business rates.

The acceptance house at standard taxes runs at **−21/day** before debt service. After a 50,000 loan it runs at about **−183/day**; high taxes (100/8 in the smoke) turn it positive at the small two-resident scale.

## 7. 30-day result

The runner now charges **3,000 per building** (165,000 total for 50 houses and 5 workshops), takes a **115,000** construction loan, starts at standard taxes, and switches to **20/4** at day 15.

| Metric | Value |
|---|---:|
| Population / jobs | 500 / 500 |
| Construction cost | 165,000 |
| Loan | 115,000 |
| Minimum balance | **−19,712** at day 15 |
| Balance after 30 days | **623** |
| Debt after 30 days | 105,548 |
| Daily net after recovery | **+1,357** |
| Bankrupt | no |
| Happiness | 0.896 |
| Food / water / rest | 1.00 / 1.00 / 1.00 |

The city dips below zero but stays above the bankruptcy threshold, then returns positive after the tax change. The average commute is 136.4 m and is covered in [[56 - Traffic]]. This is the first version of “near-bankruptcy is recoverable” rather than a proof that the default tax rate is balanced.

City checksum: `623f39c61b71b68a`. Economy checksum: `1c213cc40278a13b`.

### 7.1 Campaign clock and live financing (2026-11-23)

`cargo run --release -p townsmith-bench --bin city_loop -- --campaign-days --days 30` runs the mid scenario on the campaign clock: `construction_time_scale=campaign_days`, `campaign_seconds_per_day=60`, `construction_days=3.0`, city checksum `015eb7cee1357bf4`, construction checksum `69853300b1fa26fa`.

`cargo run --release -p townsmith-bench --bin financing -- --live` consumes the same phase schedule and campaign clock. With the shipping 20/4 policy, a 250k loan book, and the 500k debt cap it reports checksum `acb418b780e0b076`; the Industrial scenario completes 8 buildings and goes bankrupt on day 74, and the Modern scenario on day 65. That is a financing-gap result, not a balance target.

The infrastructure cost smoke (`infra_cost --smoke`, checksum `a920cf0c4eb9a4f1`) covers the utility/service operating tables; campaign build lead time is in [[77 - Infrastructure Costs]].

## 8. Bridge

| Method | Purpose |
|---|---|
| `economy_state()` | `open`, seed, balance, rates, construction spent, days, debt, loan count, interest/payment per day, daily net, bankrupt, can borrow, checksum, additive `loans[]` rows with projections, plus read-only `loan_rate_per_day`, `loan_term_days`, `max_loan`, `max_total_debt`, and `max_loans` |
| `economy_tick(seed, seconds)` | Advance taxes, wages, building + infrastructure upkeep, and loan service |
| `economy_set_taxes(seed, resident, business)` | Set rates; creates the ledger if needed |
| `economy_borrow(seed, amount)` | Borrow with the default rate and term; specific refusals `invalid_amount`, `too_many_loans`, `max_debt`, `bankrupt` (fallback `loan_rejected`) |
| `economy_repay_loan(seed, index, amount)` | Early repay one loan (capped at outstanding principal), returning state plus `repaid_index`, `charged`, `remaining_principal`, `paid_off` |
| `economy_checksum()` | Stable FNV checksum |
| `economy_clear()` | Close and clear the ledger |
| `budget_breakdown(seed)` | Derived monthly breakdown: ten ledger categories, per-category contributors, optional painted-zone split of resident/business tax, period, signed totals; no save field or checksum |
| `district_budget_state(seed)` | Read-only monthly attribution by named district policy / settlement fallback / outside bucket; counts, zone mix, resident/business/settlement tax, wages, building/utility/civic upkeep, funding percent/mean, net contribution, citywide reference and `reconciles`; no save field or checksum |

`economy_tick` reads the city summary first (population, employed, completed buildings), then locks the treasury. It holds no city locks while charging the treasury.

`budget_breakdown` is a read-only projection, not a second ledger. `core_city::budget` takes one snapshot of the treasury's rates, `days_elapsed`, settlement surcharge, loan service, and the derived counts, then returns one 30-day game month at those rates. District weights are neutral, matching `economy_state().daily_net`. Construction and refunds are `None` (the bridge sends `available=false`) because the ledger stores construction as a cumulative spend and has no refund counter or monthly bucket; the dashboard shows `—` rather than a zero. Contributors are ranked from the utility, service, and loan records the bridge already reads. When painted zone cells exist, the payload also carries `zones_available` plus `zone_residential`, `zone_commercial`, and `zone_industrial`: an additive split that redistributes the same resident and business totals by painted cells and the per-zone `ZoneTaxRates` (neutral rates split by cell mix). It never changes the aggregate rows or the total, and a store with no home or work cells keeps `zones_available=false` rather than fabricating a split. Adding windowed month buckets later is an additive ledger change, not a change to this payload's shape.
Adding windowed month buckets later is an additive ledger change, not a change to this payload's shape.

`district_budget_state(seed)` is the district/settlement attribution over the same ledger and is also a read-only projection. It groups placements, painted cells, operational utility/service sites, residents, and employed workers by the smallest-id containing district policy first (`policy_at`), the owning settlement fallback where no policy covers the point (`owner_at`, rounded centre), and one explicit outside bucket when needed. Each row reuses `core_city::budget::monthly_budget` for one 30-day month at the live rates with neutral D-030/D-031 weights, and reports resident/business/settlement tax, wages, building/utility/civic upkeep, service funding percent/mean, and net contribution. The stored `settlement_tax_per_day` line is split to the D-039 home/workplace settlements of the existing `settlement_tax_basis` so rows still reconcile to `budget_breakdown`; `loan_service` remains citywide and `construction`/`refunds` stay absent with reason `no_monthly_window`. Reconciliation is checked against the citywide attributable lines within `1e-6` relative/absolute tolerance. A closed treasury keeps counts/mix/funding but omits monthly amounts (`open=false`); neutral or empty worlds keep save bytes and checksums unchanged, and no save field is added.

## 9. Save/load

`world_save` writes an optional `economy` object, including outstanding loans. `world_load`:

- parses and validates the object;
- rejects a seed different from the expected seed;
- replaces the treasury with the rest of the world only after all stores validate;
- leaves it closed for old saves without the field.

Old economy saves without `loans` load with no debt. Loan balances, rates, and payments are validated on load. A corrupt debt total or invalid rate is rejected as `invalid_economy`. Early repayment writes only the existing `balance` and `loans` fields (removing a paid-off loan); no new save key is added, so pristine and no-loan saves stay byte-identical.

## 10. HUD and controls

```text
Treasury: 98859 balance · -21/day · tax 8/4
Treasury: 148859 balance · -183/day · tax 8/4 · debt 50000
Treasury: 100 balance · +9/day · tax 100/8 · debt 50000
BANKRUPT · -50000 balance · +0/day · tax 20/8 · debt 0
```

- `T` cycles tax policy.
- `L` borrows 50,000.
- The status panel shows debt when non-zero and prefixes `BANKRUPT`.

The world-scene smoke checks:

- a rejected first placement leaves the treasury closed (no seed-poisoning side effect);
- placement charged exactly the 3% Survey installment and debited the same amount; later phase boundaries charge the rest;
- the acceptance house starts negative at standard taxes;
- borrowing 50,000 raises cash and debt by exactly the same amount;
- high taxes turn daily net positive;
- save → clear → load preserves balance, daily net, debt, and treasury checksum;
- marker `economy=ok` (checked by `scripts/smoke_world_scene.sh`).

## 11. Tests

- `core_city::economy`: 40 tests, including starting balance, income/expenses, clamped rates, bankruptcy, construction affordability, loan cash/interest/repayment, payoff, early repayment full/partial/cap/refusal/determinism/save-shape, bankruptcy borrowing block, payment underflow, debt limit, daily net, JSON/checksum, old-save debt default, invalid balance, infrastructure defaults/cost/legacy equivalence/roundtrip, and the policy tax/service weights.
- `godot_ext`: 142 tests, including economy JSON/loan roundtrip, old-save loans default, and invalid balance.
- `core_city` total **535**; `core_structure` **22**; bridge **142**; workspace **1154 tests** (1149 unit/integration + 5 doctests); 30-day runner 9 tests. Verified on 2026-11-23 at master `a39a6bd`.
- `city_loop` bin test asserts construction spending, debt, positive final balance, and no bankruptcy.
- 30-day city-loop checksum: `623f39c61b71b68a`.


> [!note] Phase billing and campaign clock (2026-11-23)
> D-028's installment schedule is implemented: placement charges the 3% Survey installment, `construction_tick` charges each later phase boundary, and an unaffordable installment sets `stall_reason = "payment"` until the treasury can pay it. Legacy zero-cost sites remain prepaid. D-029's campaign clock is opt-in (`--campaign-days`, HUD F8), and `financing --live` consumes the phase schedule on that clock. Both ADRs remain **Proposed** pending balance sign-off and a measured campaign run; see [[10 - Decisions]].

## 12. Limits

- Construction is billed in phase installments; the developer clock still completes sites in seconds, and the campaign clock remains opt-in.
- No refunds, cancellation accounting, or asset sales.
- Loan interest is simple and fixed; no default, restructuring, or market rates.
- Bankruptcy only blocks new placements and loans; existing sites and services continue.
- Settlement `tax_rate` is stored but inert pending D-039; district tax weights (D-030) and service funding (D-031) are the only tax levers today.
- Wages remain a treasury expense and gross; no household rent or spending.
- The smoke's tiny two-resident city needs extreme taxes to show a positive net; the 50-house runner is the meaningful recovery case.
- English-only developer HUD.

## 13. Next

1. 3.8: dashboard and advisor, including loan/debt and tax controls.
2. 3.9: runner matrix and committed baselines.
3. Service funding and per-building upkeep once service buildings exist.
4. Balance the default tax/wage rates against the 30-day and 1M-scale runners.

> Construction v0 now has an opt-in `ConstructionTimeScale::CampaignDays` (default 1 game day = 60 real seconds) using the D-029 duration curve; `DeveloperSeconds` remains the default and old saves load unchanged. The bridge exposes `set_construction_time_scale`/`construction_time_scale_state` and the headless city loop has `--campaign-days [--seconds-per-day N]`; the HUD now exposes an F8 developer/campaign toggle with a campaign game-day counter; the live financing replacement is implemented in the `financing --live` model, and the remaining sign-off is D-029.
