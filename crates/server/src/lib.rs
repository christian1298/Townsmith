//! Townsmith headless server library.
//!
//! Phase 6 starts with the transport-only protocol in [`protocol`], the first
//! authoritative executor in [`world`], optional single-world persistence in
//! [`save`], and the listen/save loop in [`listen`]. The binary in `main.rs`
//! keeps the existing Phase 0 tick harness.

pub mod auth;
pub mod bans_smoke;
pub mod batch_move_smoke;
#[cfg(test)]
mod chat_faults;
pub mod chat_smoke;
pub mod journal;
pub mod journal_cli;
pub mod listen;
pub mod live_roundtrip;
pub mod load_smoke;
pub mod move_smoke;
pub mod placement;
#[cfg(test)]
mod player_faults;
pub mod pricing_smoke;
pub mod protocol;
#[cfg(test)]
mod protocol_auth_faults;
#[cfg(test)]
mod protocol_command_faults;
#[cfg(test)]
mod protocol_edit_faults;
pub mod recipe_smoke;
pub mod road_width_smoke;
pub mod save;
#[cfg(test)]
mod save_crash;
#[cfg(test)]
mod save_store_matrix;
#[cfg(test)]
mod settlement_faults;
#[cfg(test)]
mod settlement_paging_faults;
pub mod settlement_smoke;
pub mod status;
pub mod tls;
pub mod vote;
pub mod world;
