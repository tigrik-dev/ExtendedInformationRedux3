/**
 * EI_DamagePreviewHelperAPI
 *
 * Provides ability templates with access to the default damage preview and
 * defines the shared range and probability types.
 *
 * @author Mr. Nice
 */
Interface EI_DamagePreviewHelperAPI;

struct DamageInfo
{
	var string Label;
	var int Min;
	var int Max;
};

struct DamageBreakdown
{
	var int Min;
	var int Max;
	var array<DamageInfo> InfoList;
	var int Bonus;
};

/**
 * One damage result and its probability weight within a hit type.
 * Outcome builders set both damage bounds to the same value. Chance is a
 * fraction, so 0.5 represents 50%.
 */
struct DamageBreakdownOutcome
{
	var DamageBreakdown Damage;
	var float Chance;
	var bool bInstantKill;
};

/**
 * Separate damage distributions for normal hits, critical hits, and grazes.
 * Each list contains total damage conditional on that hit type. Shot chances
 * are supplied separately by the hit calculation.
 */
struct ShotDamageOutcomes
{
	var array<DamageBreakdownOutcome> Normal;
	var array<DamageBreakdownOutcome> Crit;
	var array<DamageBreakdownOutcome> Graze;
};

/**
 * Builds the default preview from the ability's effects.
 * The critical breakdown contains bonus damage, while the critical outcome
 * list contains total damage on a crit.
 *
 * @param AbilityState   Ability being evaluated.
 * @param TargetRef   Reference to the preview target.
 * @param NormalDamage   Output normal damage range and breakdown.
 * @param CritDamage   Output bonus critical damage range and breakdown.
 * @param AllowsShield   Output allowance for damage that can be applied to shields.
 * @param NormalMitigationDamage   Optional normal damage breakdown after armor mitigation.
 * @param CritMitigationDamage   Optional bonus critical damage breakdown after armor mitigation.
 * @param NormalDamageOutcomes   Optional normal hit outcomes using the armor display setting.
 * @param CritDamageOutcomes   Optional total critical hit outcomes using the armor display setting.
 */
function NormalAbilityDamagePreview(XComGameState_Ability AbilityState, StateObjectReference TargetRef, out DamageBreakdown NormalDamage, out DamageBreakdown CritDamage, out int AllowsShield, optional out DamageBreakdown NormalMitigationDamage, optional out DamageBreakdown CritMitigationDamage, optional out array<DamageBreakdownOutcome> NormalDamageOutcomes, optional out array<DamageBreakdownOutcome> CritDamageOutcomes);
