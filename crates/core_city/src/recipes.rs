//! Built-in workshop recipes for processed goods.
//!
//! Primary industries ([`crate::industry`]) produce wood, food, and hides.
//! Workshop sites consume those primary goods and turn them into processed
//! goods with a small, deterministic, data-driven recipe table. v1 ships two
//! built-in recipes as Rust constants: wood becomes planks and hides become
//! clothing. The content-document schema is unchanged; a later slice can load
//! recipe definitions from content packs without changing this model.

/// Maximum distinct processed goods kept in one industry store.
pub const MAX_PROCESSED_GOODS: usize = 16;

/// One good that recipes and workshops can move.
#[derive(Debug, Clone, Copy, PartialEq, Eq, PartialOrd, Ord, Hash)]
pub enum Good {
    /// Timber from lumberjack sites.
    Wood,
    /// Food from farms and hunting lodges.
    Food,
    /// Hides from hunting lodges.
    Hides,
    /// Processed timber from the planks recipe.
    Planks,
    /// Processed hides from the clothing recipe.
    Clothing,
}

impl Good {
    /// Every good, in stable display order.
    pub const ALL: [Self; 5] = [
        Self::Wood,
        Self::Food,
        Self::Hides,
        Self::Planks,
        Self::Clothing,
    ];

    /// Primary goods produced by industry sites.
    pub const PRIMARY: [Self; 3] = [Self::Wood, Self::Food, Self::Hides];

    /// Processed goods produced by workshop recipes.
    pub const PROCESSED: [Self; 2] = [Self::Planks, Self::Clothing];

    /// Stable lowercase identifier used in saves and payloads.
    #[must_use]
    pub const fn id(self) -> &'static str {
        match self {
            Self::Wood => "wood",
            Self::Food => "food",
            Self::Hides => "hides",
            Self::Planks => "planks",
            Self::Clothing => "clothing",
        }
    }

    /// English fallback display name.
    #[must_use]
    pub const fn name(self) -> &'static str {
        match self {
            Self::Wood => "Wood",
            Self::Food => "Food",
            Self::Hides => "Hides",
            Self::Planks => "Planks",
            Self::Clothing => "Clothing",
        }
    }

    /// Parse a stable identifier.
    #[must_use]
    pub fn parse(value: &str) -> Option<Self> {
        match value.trim().to_ascii_lowercase().as_str() {
            "wood" | "timber" => Some(Self::Wood),
            "food" => Some(Self::Food),
            "hides" | "hide" | "leather" => Some(Self::Hides),
            "planks" | "plank" | "lumber" => Some(Self::Planks),
            "clothing" | "clothes" | "cloth" => Some(Self::Clothing),
            _ => None,
        }
    }

    /// Whether this good is produced by a workshop recipe.
    #[must_use]
    pub const fn is_processed(self) -> bool {
        matches!(self, Self::Planks | Self::Clothing)
    }
}

/// One good amount in a recipe.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct RecipeGood {
    /// Good moved by the recipe.
    pub good: Good,
    /// Units per recipe batch.
    pub amount: f64,
}

/// One built-in workshop recipe.
#[derive(Debug, Clone, Copy, PartialEq)]
pub struct Recipe {
    /// Stable recipe id used in saves and payloads.
    pub id: &'static str,
    /// English fallback display name.
    pub name: &'static str,
    /// Whether the recipe needs a workshop site.
    pub workshop: bool,
    /// Inputs consumed per batch.
    pub inputs: &'static [RecipeGood],
    /// Outputs produced per batch.
    pub outputs: &'static [RecipeGood],
    /// Worker-days of work for one batch.
    pub work_per_unit: f64,
}

const PLANKS_INPUTS: [RecipeGood; 1] = [RecipeGood {
    good: Good::Wood,
    amount: 2.0,
}];
const PLANKS_OUTPUTS: [RecipeGood; 1] = [RecipeGood {
    good: Good::Planks,
    amount: 1.0,
}];
const CLOTHING_INPUTS: [RecipeGood; 1] = [RecipeGood {
    good: Good::Hides,
    amount: 2.0,
}];
const CLOTHING_OUTPUTS: [RecipeGood; 1] = [RecipeGood {
    good: Good::Clothing,
    amount: 1.0,
}];

impl Recipe {
    /// Wood (2) to planks (1), half a worker-day per batch.
    pub const PLANKS: Self = Self {
        id: "planks",
        name: "Planks",
        workshop: true,
        inputs: &PLANKS_INPUTS,
        outputs: &PLANKS_OUTPUTS,
        work_per_unit: 0.5,
    };

    /// Hides (2) to clothing (1), one worker-day per batch.
    pub const CLOTHING: Self = Self {
        id: "clothing",
        name: "Clothing",
        workshop: true,
        inputs: &CLOTHING_INPUTS,
        outputs: &CLOTHING_OUTPUTS,
        work_per_unit: 1.0,
    };

    /// Every built-in recipe, in stable display order.
    pub const ALL: [Self; 2] = [Self::PLANKS, Self::CLOTHING];

    /// Look up a built-in recipe by stable id.
    #[must_use]
    pub fn by_id(id: &str) -> Option<Self> {
        let id = id.trim().to_ascii_lowercase();
        Self::ALL.into_iter().find(|recipe| recipe.id == id)
    }

    /// The recipe a new workshop gets when no explicit one is chosen.
    #[must_use]
    pub const fn default_for_workshop() -> Self {
        Self::PLANKS
    }

    /// Sum of input units in one batch.
    #[must_use]
    pub fn input_units(&self) -> f64 {
        self.inputs.iter().map(|input| input.amount).sum()
    }

    /// Sum of output units in one batch.
    #[must_use]
    pub fn output_units(&self) -> f64 {
        self.outputs.iter().map(|output| output.amount).sum()
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn built_in_recipes_are_stable_and_parse() {
        assert_eq!(Recipe::ALL.len(), 2);
        for recipe in Recipe::ALL {
            assert_eq!(Recipe::by_id(recipe.id), Some(recipe));
            assert!(recipe.workshop, "{} needs a workshop", recipe.id);
            assert!(recipe.work_per_unit > 0.0);
            assert!(!recipe.inputs.is_empty());
            assert!(!recipe.outputs.is_empty());
        }
        assert_eq!(Recipe::by_id(" Planks "), Some(Recipe::PLANKS));
        assert_eq!(Recipe::by_id("none"), None);
        assert_eq!(Recipe::default_for_workshop(), Recipe::PLANKS);
    }

    #[test]
    fn recipes_use_known_goods_with_positive_amounts() {
        for recipe in Recipe::ALL {
            for flow in recipe.inputs.iter().chain(recipe.outputs.iter()) {
                assert!(Good::parse(flow.good.id()) == Some(flow.good));
                assert!(flow.amount > 0.0 && flow.amount.is_finite());
            }
        }
        assert_eq!(Recipe::PLANKS.input_units(), 2.0);
        assert_eq!(Recipe::PLANKS.output_units(), 1.0);
        assert_eq!(Recipe::CLOTHING.input_units(), 2.0);
        assert_eq!(Recipe::CLOTHING.output_units(), 1.0);
    }

    #[test]
    fn good_ids_round_trip_and_classify() {
        for good in Good::ALL {
            assert_eq!(Good::parse(good.id()), Some(good));
            assert_eq!(good.is_processed(), Good::PROCESSED.contains(&good));
        }
        assert_eq!(Good::parse(" LEATHER "), Some(Good::Hides));
        assert_eq!(Good::parse("unobtainium"), None);
        assert_eq!(Good::PRIMARY.len(), 3);
        assert_eq!(Good::PROCESSED.len(), 2);
    }
}
