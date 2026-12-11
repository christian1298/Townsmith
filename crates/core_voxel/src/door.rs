//! Door entity model for the 1 x 2 x 1 door brush.
//!
//! A door occupies a single horizontal cell in the closed position and is two
//! voxels tall. An [`DoorAxis`] names the horizontal axis the closed leaf runs
//! along; the door is one voxel thick on the perpendicular horizontal axis.
//! Opening the door rotates the leaf 90 degrees about the vertical hinge
//! column into the neighbouring cell across that thickness.
//!
//! The model is pure data: it does not read or write a [`VoxelVolume`], does
//! not mesh anything, and has no save or network representation yet.
//!
//! [`VoxelVolume`]: crate::VoxelVolume

use std::error::Error;
use std::fmt;

/// Horizontal axis the closed door leaf runs along.
///
/// The door is one voxel thick on the other horizontal axis and swings into a
/// cell on that axis.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum DoorAxis {
    /// The leaf runs along X and is thin along Z; it swings in Z.
    X,
    /// The leaf runs along Z and is thin along X; it swings in X.
    Z,
}

impl DoorAxis {
    /// Stable data-first tag, used by future save and network decoding.
    #[must_use]
    pub const fn tag(self) -> &'static str {
        match self {
            Self::X => "x",
            Self::Z => "z",
        }
    }

    /// Decode a stable tag.
    ///
    /// # Errors
    ///
    /// Returns [`DoorError::InvalidAxis`] when `tag` is neither `x` nor `z`.
    pub fn from_tag(tag: &str) -> Result<Self, DoorError> {
        match tag {
            "x" => Ok(Self::X),
            "z" => Ok(Self::Z),
            _ => Err(DoorError::InvalidAxis),
        }
    }

    /// Signed horizontal offset of the open leaf, in cells.
    ///
    /// `Left` is the negative side of the axis perpendicular to `axis`;
    /// `Right` is the positive side. See [`DoorHinge`].
    const fn swing_offset(self, hinge: DoorHinge) -> [i32; 3] {
        let sign = match hinge {
            DoorHinge::Left => -1,
            DoorHinge::Right => 1,
        };
        match self {
            Self::X => [0, 0, sign],
            Self::Z => [sign, 0, 0],
        }
    }
}

/// Which side of the door the leaf swings toward.
///
/// `Left` means the negative direction of the horizontal axis perpendicular to
/// [`DoorSpec::axis`]; `Right` means the positive direction. This is an
/// axis-relative convention, not handedness as seen from a viewer.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum DoorHinge {
    /// Swing toward the negative perpendicular cell.
    Left,
    /// Swing toward the positive perpendicular cell.
    Right,
}

impl DoorHinge {
    /// Stable data-first tag, used by save and network encoding.
    #[must_use]
    pub const fn tag(self) -> &'static str {
        match self {
            Self::Left => "left",
            Self::Right => "right",
        }
    }

    /// Decode a stable tag.
    ///
    /// # Errors
    ///
    /// Returns [`DoorError::InvalidHinge`] when `tag` is neither `left` nor
    /// `right`.
    pub fn from_tag(tag: &str) -> Result<Self, DoorError> {
        match tag {
            "left" => Ok(Self::Left),
            "right" => Ok(Self::Right),
            _ => Err(DoorError::InvalidHinge),
        }
    }
}

/// Whether the leaf currently blocks the closed footprint or the open swing.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum DoorState {
    /// The leaf occupies [`DoorSpec::cells`].
    Closed,
    /// The leaf occupies [`DoorSpec::swing`].
    Open,
}

/// Errors returned by door validation and decoding.
///
/// The [`DoorError::code`] strings are stable; use them in logs, tests, and
/// protocol messages instead of the display text.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub enum DoorError {
    /// The origin, upper cell, or open swing lies outside the target bounds.
    OutOfBounds,
    /// A serialized axis tag was neither `x` nor `z`.
    InvalidAxis,
    /// A serialized hinge tag was neither `left` nor `right`.
    InvalidHinge,
}

impl DoorError {
    /// Stable machine-readable code.
    #[must_use]
    pub const fn code(self) -> &'static str {
        match self {
            Self::OutOfBounds => "door.out_of_bounds",
            Self::InvalidAxis => "door.invalid_axis",
            Self::InvalidHinge => "door.invalid_hinge",
        }
    }
}

impl fmt::Display for DoorError {
    fn fmt(&self, f: &mut fmt::Formatter<'_>) -> fmt::Result {
        match self {
            Self::OutOfBounds => write!(f, "door: origin or swing is outside the target bounds"),
            Self::InvalidAxis => write!(f, "door: axis must be x or z"),
            Self::InvalidHinge => write!(f, "door: hinge must be left or right"),
        }
    }
}

impl Error for DoorError {}

/// A 1 x 2 x 1 door placed at `origin`, the lower cell.
///
/// The upper cell is `origin + [0, 1, 0]`. [`Self::cells`] always reports the
/// closed footprint, even when [`Self::state`] is [`DoorState::Open`];
/// [`Self::swing`] always reports the open footprint.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Hash)]
pub struct DoorSpec {
    /// Lower cell of the door.
    pub origin: [u32; 3],
    /// Horizontal axis the closed leaf runs along.
    pub axis: DoorAxis,
    /// Side the leaf swings toward.
    pub hinge: DoorHinge,
    /// Current leaf position.
    pub state: DoorState,
}

impl DoorSpec {
    /// The two cells of the closed footprint: lower, then upper.
    #[must_use]
    pub fn cells(&self) -> [[u32; 3]; 2] {
        let [x, y, z] = self.origin;
        [[x, y, z], [x, y.saturating_add(1), z]]
    }

    /// The two cells of the open footprint: lower, then upper.
    ///
    /// The closed band is rotated 90 degrees about the hinge column into the
    /// neighbouring cell across the door's thickness:
    ///
    /// | axis | hinge   | open cell offset from `origin` |
    /// |------|---------|-------------------------------|
    /// | `X`  | `Left`  | `[0, 0, -1]`                  |
    /// | `X`  | `Right` | `[0, 0, 1]`                   |
    /// | `Z`  | `Left`  | `[-1, 0, 0]`                  |
    /// | `Z`  | `Right` | `[1, 0, 0]`                   |
    ///
    /// This method is total. For an invalid placement a negative component
    /// saturates to `0` and an overflowing upper cell saturates to
    /// [`u32::MAX`]; use [`Self::checked_swing`] or [`Self::validate`] to
    /// reject those placements.
    #[must_use]
    pub fn swing(&self) -> [[u32; 3]; 2] {
        self.swing_signed().map(saturate_cell)
    }

    /// The two open-footprint cells, or [`DoorError::OutOfBounds`] when either
    /// falls outside the half-open `bounds` extent.
    ///
    /// # Errors
    ///
    /// Returns [`DoorError::OutOfBounds`] if a swing cell has a negative
    /// coordinate or is not below the matching bound.
    pub fn checked_swing(&self, bounds: [u32; 3]) -> Result<[[u32; 3]; 2], DoorError> {
        let [lower, upper] = self.swing_signed();
        Ok([checked_cell(lower, bounds)?, checked_cell(upper, bounds)?])
    }

    /// Validate the placement against a volume extent.
    ///
    /// `bounds` is the half-open size of the target volume: a cell `[x, y, z]`
    /// is inside when each coordinate is below the matching bound. The origin,
    /// the upper cell, and both swing cells must be inside. A bound shorter
    /// than two voxels on Y rejects every door, so non-zero height is implied.
    ///
    /// # Errors
    ///
    /// Returns [`DoorError::OutOfBounds`] when any required cell is outside
    /// `bounds`.
    pub fn validate(&self, bounds: [u32; 3]) -> Result<(), DoorError> {
        let [x, y, z] = self.origin.map(i64::from);
        checked_cell([x, y, z], bounds)?;
        checked_cell([x, y + 1, z], bounds)?;
        self.checked_swing(bounds)?;
        Ok(())
    }

    /// Signed swing cells, before bounds checking or saturation.
    fn swing_signed(&self) -> [[i64; 3]; 2] {
        let [x, y, z] = self.origin.map(i64::from);
        let [dx, dy, dz] = self.axis.swing_offset(self.hinge).map(i64::from);
        let lower = [x + dx, y + dy, z + dz];
        [lower, [lower[0], lower[1] + 1, lower[2]]]
    }
}

/// Convert a signed cell to `u32`, saturating out-of-range components.
fn saturate_cell(cell: [i64; 3]) -> [u32; 3] {
    cell.map(|value| u32::try_from(value).unwrap_or(if value < 0 { 0 } else { u32::MAX }))
}

/// Convert and bounds-check one signed cell.
fn checked_cell(cell: [i64; 3], bounds: [u32; 3]) -> Result<[u32; 3], DoorError> {
    let mut out = [0_u32; 3];
    for ((slot, value), bound) in out.iter_mut().zip(cell).zip(bounds) {
        if value < 0 || value >= i64::from(bound) {
            return Err(DoorError::OutOfBounds);
        }
        *slot = u32::try_from(value).map_err(|_| DoorError::OutOfBounds)?;
    }
    Ok(out)
}

#[cfg(test)]
mod tests {
    use super::*;

    const BOUNDS: [u32; 3] = [16, 16, 16];

    fn door(axis: DoorAxis, hinge: DoorHinge) -> DoorSpec {
        DoorSpec {
            origin: [4, 3, 4],
            axis,
            hinge,
            state: DoorState::Closed,
        }
    }

    #[test]
    fn cells_are_lower_then_upper() {
        let spec = door(DoorAxis::X, DoorHinge::Left);
        assert_eq!(spec.cells(), [[4, 3, 4], [4, 4, 4]]);
    }

    #[test]
    fn swing_x_left_uses_negative_z() {
        let spec = door(DoorAxis::X, DoorHinge::Left);
        assert_eq!(spec.swing(), [[4, 3, 3], [4, 4, 3]]);
    }

    #[test]
    fn swing_x_right_uses_positive_z() {
        let spec = door(DoorAxis::X, DoorHinge::Right);
        assert_eq!(spec.swing(), [[4, 3, 5], [4, 4, 5]]);
    }

    #[test]
    fn swing_z_left_uses_negative_x() {
        let spec = door(DoorAxis::Z, DoorHinge::Left);
        assert_eq!(spec.swing(), [[3, 3, 4], [3, 4, 4]]);
    }

    #[test]
    fn swing_z_right_uses_positive_x() {
        let spec = door(DoorAxis::Z, DoorHinge::Right);
        assert_eq!(spec.swing(), [[5, 3, 4], [5, 4, 4]]);
    }

    #[test]
    fn state_does_not_move_cells_or_swing() {
        let closed = door(DoorAxis::X, DoorHinge::Right);
        let open = DoorSpec {
            state: DoorState::Open,
            ..closed
        };
        assert_eq!(open.cells(), closed.cells());
        assert_eq!(open.swing(), closed.swing());
    }

    #[test]
    fn validate_accepts_a_door_inside_bounds() {
        assert_eq!(door(DoorAxis::X, DoorHinge::Left).validate(BOUNDS), Ok(()));
        assert_eq!(
            door(DoorAxis::Z, DoorHinge::Right).validate([6, 6, 6]),
            Ok(())
        );
    }

    #[test]
    fn validate_rejects_origin_out_of_bounds() {
        let spec = DoorSpec {
            origin: [16, 3, 4],
            ..door(DoorAxis::X, DoorHinge::Left)
        };
        assert_eq!(spec.validate(BOUNDS), Err(DoorError::OutOfBounds));
    }

    #[test]
    fn validate_rejects_upper_cell_out_of_bounds() {
        let spec = DoorSpec {
            origin: [2, 3, 2],
            ..door(DoorAxis::X, DoorHinge::Left)
        };
        assert_eq!(spec.validate([8, 4, 8]), Err(DoorError::OutOfBounds));
    }

    #[test]
    fn validate_rejects_one_voxel_height() {
        let spec = DoorSpec {
            origin: [0, 0, 0],
            ..door(DoorAxis::X, DoorHinge::Right)
        };
        assert_eq!(spec.validate([8, 1, 8]), Err(DoorError::OutOfBounds));
    }

    #[test]
    fn validate_rejects_swing_out_of_bounds() {
        let x_left = DoorSpec {
            origin: [4, 0, 0],
            ..door(DoorAxis::X, DoorHinge::Left)
        };
        assert_eq!(x_left.validate(BOUNDS), Err(DoorError::OutOfBounds));
        let z_left = DoorSpec {
            origin: [0, 0, 4],
            ..door(DoorAxis::Z, DoorHinge::Left)
        };
        assert_eq!(z_left.validate(BOUNDS), Err(DoorError::OutOfBounds));
    }

    #[test]
    fn checked_swing_matches_swing_and_rejects_edges() {
        let spec = door(DoorAxis::X, DoorHinge::Right);
        assert_eq!(spec.checked_swing(BOUNDS), Ok(spec.swing()));

        let edge = DoorSpec {
            origin: [0, 0, 0],
            axis: DoorAxis::Z,
            hinge: DoorHinge::Left,
            state: DoorState::Closed,
        };
        assert_eq!(edge.checked_swing(BOUNDS), Err(DoorError::OutOfBounds));
    }

    #[test]
    fn error_codes_and_axis_tags_are_stable() {
        assert_eq!(DoorError::OutOfBounds.code(), "door.out_of_bounds");
        assert_eq!(DoorError::InvalidAxis.code(), "door.invalid_axis");
        assert_eq!(DoorError::InvalidHinge.code(), "door.invalid_hinge");
        assert_eq!(DoorAxis::X.tag(), "x");
        assert_eq!(DoorAxis::Z.tag(), "z");
        assert_eq!(DoorAxis::from_tag("x"), Ok(DoorAxis::X));
        assert_eq!(DoorAxis::from_tag("z"), Ok(DoorAxis::Z));
        assert_eq!(DoorAxis::from_tag("y"), Err(DoorError::InvalidAxis));
        assert_eq!(DoorHinge::Left.tag(), "left");
        assert_eq!(DoorHinge::Right.tag(), "right");
        assert_eq!(DoorHinge::from_tag("left"), Ok(DoorHinge::Left));
        assert_eq!(DoorHinge::from_tag("right"), Ok(DoorHinge::Right));
        assert_eq!(DoorHinge::from_tag("east"), Err(DoorError::InvalidHinge));
        assert_eq!(
            DoorError::InvalidAxis.to_string(),
            "door: axis must be x or z"
        );
    }
}
