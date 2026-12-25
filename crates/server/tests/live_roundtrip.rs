//! Live-pack placed-building save/load roundtrip (D-045, docs/91 §10).
//!
//! Exercises the real `ServerWorld` placement, atomic file save, outer-v3
//! content identity, strict same-pack reload, and the fail-closed missing-pack
//! / other-pack / base-save paths against the committed `copper:age` pack.

use townsmith_server::live_roundtrip::run_live_pack_roundtrip_smoke;

/// Canonical `blake3` documents checksum of the committed `copper:age` pack.
const COPPER_CHECKSUM: &str =
    "blake3:42ea34c0329e518221f91aeb464b3ad6806122af451afb3201e5811e40e7fab0";

fn assert_hex16(value: &str) {
    assert_eq!(value.len(), 16, "expected 16 hex digits, got {value}");
    assert!(
        value
            .bytes()
            .all(|byte| byte.is_ascii_digit() || (b'a'..=b'f').contains(&byte)),
        "expected lowercase hex digits, got {value}"
    );
}

#[test]
fn live_pack_placed_building_roundtrip_is_deterministic() {
    let first = run_live_pack_roundtrip_smoke().expect("first live-pack roundtrip");
    let second = run_live_pack_roundtrip_smoke().expect("second live-pack roundtrip");
    assert_eq!(
        first, second,
        "two independent roundtrip runs must produce identical reports"
    );

    assert!(first.placed, "live-priced placement accepted");
    assert!(first.cost, "derived cost overrides authored cost");
    assert!(first.site, "construction site total/installment survive");
    assert!(first.treasury, "treasury charge survives");
    assert!(first.save, "atomic v3 save and no residue");
    assert!(first.reload, "same-pack reload reproduces bytes/checksums");
    assert!(first.placement, "placement record/view/checksum survive");
    assert!(first.identity, "outer v3 content identity survives");
    assert!(first.missing, "loading without the live pack fails closed");
    assert!(first.readonly, "read-only inspection refuses mutation/save");
    assert!(first.mismatch, "other live pack identity mismatches");
    assert!(first.base, "base-only save boundary stays fail-closed");

    assert_hex16(&first.checksum);
    assert_eq!(first.content_checksum, COPPER_CHECKSUM);
}
