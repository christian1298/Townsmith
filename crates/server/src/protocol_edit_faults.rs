//! D-038 placement-edit wire bounds and role pins.

use crate::protocol::{
    placement_edit_checksum_hex, PlacementEditOp, PLACEMENT_EDITS_PAGE_CAP,
    PLACEMENT_EDIT_BATCH_CAP,
};
use crate::world::ClientRole;

#[test]
fn batch_and_page_caps_are_distinct_and_pinned() {
    assert_eq!(PLACEMENT_EDIT_BATCH_CAP, 1_024);
    assert_eq!(PLACEMENT_EDIT_BATCH_CAP, core_city::MAX_EDITS_PER_BATCH);
    assert_eq!(PLACEMENT_EDITS_PAGE_CAP, 4_096);
}

#[test]
fn checksum_projection_is_sixteen_lowercase_hex() {
    assert_eq!(placement_edit_checksum_hex(0), "0000000000000000");
    assert_eq!(placement_edit_checksum_hex(u64::MAX), "ffffffffffffffff");
}

#[test]
fn placement_edit_op_rejects_unknown_fields() {
    let error =
        serde_json::from_str::<PlacementEditOp>(r#"{"pos":[1,2,3],"material":4,"extra":true}"#)
            .expect_err("unknown field");
    assert!(error.to_string().contains("unknown field"));
    let ok: PlacementEditOp =
        serde_json::from_str(r#"{"pos":[1,2,3],"material":4}"#).expect("known fields");
    assert_eq!(ok.pos, [1, 2, 3]);
    assert_eq!(ok.material, 4);
}

#[test]
fn edit_commands_require_mayor_and_list_requires_viewer() {
    assert_eq!(
        ClientRole::required_role("edit_placement_voxels"),
        ClientRole::Mayor
    );
    assert_eq!(
        ClientRole::required_role("placement_edits"),
        ClientRole::Viewer
    );
}
