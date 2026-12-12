//! Placement material pricing from the active runtime content registry.
//!
//! A live content pack defines each material's `cost_per_litre`. A blueprint's
//! numeric voxel material ids index the pack palette: `0` is air and
//! `index + 1` maps to [`RuntimeContent::material_palette`] order (material IDs
//! sorted ascending, base and live together). Base-only worlds do not call
//! this module; they keep charging the blueprint's authored
//! `stats.material_cost`.
//!
//! The lookup validates the stored price rather than trusting the loader:
//! every price used for a charge must be finite and non-negative, and bad data
//! returns [`MaterialPriceError`] with the stable `content.material_price_invalid`
//! code instead of poisoning a treasury balance.

use std::collections::BTreeMap;
use std::error::Error;
use std::fmt;

use crate::runtime_content::RuntimeContent;

/// Stable diagnostic code for an unusable material price.
pub const MATERIAL_PRICE_INVALID_CODE: &str = "content.material_price_invalid";

/// Why a runtime material price could not be used.
#[derive(Debug, Clone, PartialEq)]
pub struct MaterialPriceError {
    /// Material content id, or `material:<n>` for a palette slot.
    pub material_id: String,
    /// Rejected price value.
    pub value: f64,
}

impl MaterialPriceError {
    /// Stable `content.*` code for diagnostics and test pins.
    #[must_use]
    pub const fn code(&self) -> &'static str {
        MATERIAL_PRICE_INVALID_CODE
    }
}

impl fmt::Display for MaterialPriceError {
    fn fmt(&self, formatter: &mut fmt::Formatter<'_>) -> fmt::Result {
        write!(
            formatter,
            "material {} price must be finite and non-negative, found {}",
            self.material_id, self.value
        )
    }
}

impl Error for MaterialPriceError {}

/// Validate one unit price before it can reach a placement charge.
///
/// # Errors
///
/// Returns [`MaterialPriceError`] when `price` is non-finite or negative.
pub fn validate_material_price(material_id: &str, price: f64) -> Result<f64, MaterialPriceError> {
    if !price.is_finite() || price < 0.0 {
        return Err(MaterialPriceError {
            material_id: material_id.to_owned(),
            value: price,
        });
    }
    Ok(price)
}

/// Unit price for `material_id`, when the registry defines it.
///
/// `Ok(None)` means the registry has no such material; bad stored data is an
/// error rather than a silent fallback.
///
/// # Errors
///
/// Returns [`MaterialPriceError`] when the resolved definition's
/// `cost_per_litre` is non-finite or negative.
pub fn material_price(
    registry: &RuntimeContent,
    material_id: &str,
) -> Result<Option<f64>, MaterialPriceError> {
    registry
        .material(material_id)
        .map(|definition| validate_material_price(&definition.id, definition.cost_per_litre))
        .transpose()
}

/// Every defined material price, keyed by content id.
///
/// # Errors
///
/// Returns the first [`MaterialPriceError`] in material order.
pub fn material_prices(
    registry: &RuntimeContent,
) -> Result<BTreeMap<String, f64>, MaterialPriceError> {
    registry
        .material_palette()
        .into_iter()
        .map(|definition| {
            validate_material_price(&definition.id, definition.cost_per_litre)
                .map(|price| (definition.id.clone(), price))
        })
        .collect()
}

/// Palette-ordered `(content id, unit price)` pairs.
///
/// `index + 1` is the numeric voxel material id; `0` is air.
/// A live pack therefore exposes its materials as `1..=N` in ID order.
/// Base-only worlds never call this.
///
/// # Errors
///
/// Returns [`MaterialPriceError`] for a non-finite or negative stored price.
pub fn material_palette_prices(
    registry: &RuntimeContent,
) -> Result<Vec<(String, f64)>, MaterialPriceError> {
    registry
        .material_palette()
        .into_iter()
        .map(|definition| {
            validate_material_price(&definition.id, definition.cost_per_litre)
                .map(|price| (definition.id.clone(), price))
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;
    use crate::content_docs::ContentDocuments;
    use crate::registry::{MaterialCategory, MaterialDef};

    fn material(id: &str, cost: f64) -> MaterialDef {
        MaterialDef {
            id: id.to_owned(),
            name_key: "content.material.test".to_owned(),
            category: MaterialCategory::Metal,
            density_kg_m3: 7850.0,
            color: [0.5, 0.5, 0.5],
            cost_per_litre: cost,
            tags: vec!["test".to_owned()],
            draft: false,
        }
    }

    fn registry(materials: Vec<MaterialDef>) -> RuntimeContent {
        let mut documents = ContentDocuments::empty();
        documents.materials.materials = materials;
        RuntimeContent::build(&documents, None).expect("registry")
    }

    #[test]
    fn looks_up_a_defined_material_price() {
        let registry = registry(vec![material("test:steel", 0.3)]);
        assert_eq!(
            material_price(&registry, "test:steel").expect("price"),
            Some(0.3)
        );
        assert_eq!(
            material_price(&registry, "test:absent").expect("absent"),
            None
        );
    }

    #[test]
    fn rejects_non_finite_and_negative_prices() {
        for price in [f64::NAN, f64::INFINITY, f64::NEG_INFINITY, -0.1] {
            let error = validate_material_price("test:steel", price).expect_err("invalid");
            assert_eq!(error.code(), MATERIAL_PRICE_INVALID_CODE);
            assert_eq!(error.material_id, "test:steel");
            assert_eq!(error.value.to_bits(), price.to_bits());
        }
        assert_eq!(
            validate_material_price("test:free", 0.0).expect("free is valid"),
            0.0
        );
    }

    #[test]
    fn palette_prices_follow_registry_id_order_and_skip_air() {
        let registry = registry(vec![
            material("test:second", 2.0),
            material("test:first", 1.0),
        ]);
        let palette = material_palette_prices(&registry).expect("palette");
        assert_eq!(
            palette,
            vec![
                ("test:first".to_owned(), 1.0),
                ("test:second".to_owned(), 2.0)
            ]
        );
    }

    #[test]
    fn all_prices_are_indexed_by_content_id() {
        let registry = registry(vec![
            material("test:steel", 0.3),
            material("test:oak", 0.08),
        ]);
        let prices = material_prices(&registry).expect("prices");
        assert_eq!(prices.len(), 2);
        assert_eq!(prices.get("test:steel"), Some(&0.3));
        assert_eq!(prices.get("test:oak"), Some(&0.08));
    }

    #[test]
    fn empty_registry_has_no_prices() {
        let registry = registry(Vec::new());
        assert!(material_palette_prices(&registry)
            .expect("palette")
            .is_empty());
        assert!(material_prices(&registry).expect("prices").is_empty());
        assert_eq!(
            material_price(&registry, "test:steel").expect("absent"),
            None
        );
    }
}
