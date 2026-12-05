/**
 * DamageOutcomeLib
 *
 * Builds and combines damage probability distributions for shot previews.
 * Expected Damage uses their weighted means. Kill Chance uses the probability
 * of meeting a damage threshold.
 */
class DamageOutcomeLib extends Object dependson(EI_DamagePreviewHelperAPI);

`include(ExtendedInformationRedux3\Src\ExtendedInformationRedux3\EIR_LoggerMacros.uci)

/**
 * Builds the raw weapon damage distribution before hit type and modifiers.
 * Highlander rolls the combined spread once. Each PlusOne percentage then
 * splits the current outcomes into unchanged and +1 damage branches.
 *
 * @param Damage   Combined base damage from the applicable damage components.
 * @param Spread   Combined spread on either side of the base damage.
 * @param PlusOneChances   Independent +1 damage chances as integer percentages.
 * @param Outcomes   Output distribution with equal damage values merged.
 */
static function BuildWeaponOutcomes(int Damage, int Spread, const out array<int> PlusOneChances, out array<DamageBreakdownOutcome> Outcomes)
{
	local array<DamageBreakdownOutcome> Previous;
	local DamageBreakdownOutcome Outcome;
	local int ChancePercent;
	local float Chance, UnchangedChance, IncreasedChance;
	local bool bTrace;

	bTrace = class'EIR_Logger'.default.bEnableTrace;
	BuildUniformOutcomes(Damage - Max(0, Spread), Damage + Max(0, Spread), Outcomes);
	foreach PlusOneChances(ChancePercent)
	{
		Chance = float(Clamp(ChancePercent, 0, 100)) / 100.0;
		if (Chance <= 0.0)
			continue;

		Previous = Outcomes;
		Outcomes.Length = 0;
		foreach Previous(Outcome)
		{
			UnchangedChance = Outcome.Chance * (1.0 - Chance);
			IncreasedChance = Outcome.Chance * Chance;
			if (bTrace)
			{
				`TRACE("OUTCOME_PLUSONE: InputDamage=" @ Outcome.Damage.Min @ "InputChance=" @ Outcome.Chance
					@ "PlusOneChance=" @ Chance @ "UnchangedChance=" @ UnchangedChance @ "IncreasedChance=" @ IncreasedChance);
			}
			AddOutcome(Outcomes, Outcome.Damage.Min, UnchangedChance, "PlusOne");
			AddOutcome(Outcomes, Outcome.Damage.Min + 1, IncreasedChance, "PlusOne");
		}
	}
}

/**
 * Replaces the output with equally likely integer damage values over an
 * inclusive range. Reversed bounds are swapped.
 *
 * @param MinDamage   First damage bound.
 * @param MaxDamage   Second damage bound.
 * @param Outcomes   Output distribution.
 */
static function BuildUniformOutcomes(int MinDamage, int MaxDamage, out array<DamageBreakdownOutcome> Outcomes)
{
	local int Damage, Swap;
	local DamageBreakdownOutcome Outcome;

	Outcomes.Length = 0;
	if (MinDamage > MaxDamage)
	{
		Swap = MinDamage;
		MinDamage = MaxDamage;
		MaxDamage = Swap;
	}

	Outcome.Chance = 1.0 / float(MaxDamage - MinDamage + 1);
	for (Damage = MinDamage; Damage <= MaxDamage; ++Damage)
	{
		Outcome.Damage.Min = Damage;
		Outcome.Damage.Max = Damage;
		Outcomes.AddItem(Outcome);
	}
}

/**
 * Adds a damage result or adds its probability weight to a matching value.
 * Outcomes with zero or negative weight are discarded.
 *
 * @param Outcomes   Distribution to update.
 * @param Damage   Exact damage value.
 * @param Chance   Probability weight as a fraction.
 * @param TraceContext   Optional label printed when a merge is traced.
 * @param bInstantKill   Whether this outcome is a guaranteed kill independent of damage.
 */
static function AddOutcome(out array<DamageBreakdownOutcome> Outcomes, int Damage, float Chance, optional string TraceContext, optional bool bInstantKill)
{
	local int Index;
	local DamageBreakdownOutcome Outcome;

	if (Chance <= 0.0)
		return;
	if (bInstantKill)
		Damage = 0;

	for (Index = 0; Index < Outcomes.Length; ++Index)
	{
		if (Outcomes[Index].Damage.Min == Damage && Outcomes[Index].bInstantKill == bInstantKill)
		{
			if (TraceContext != "" && class'EIR_Logger'.default.bEnableTrace)
			{
				`TRACE("OUTCOME_MERGE:" @ TraceContext @ "Damage=" @ Damage @ "ExistingChance=" @ Outcomes[Index].Chance
					@ "AddedChance=" @ Chance @ "CombinedChance=" @ (Outcomes[Index].Chance + Chance));
			}
			Outcomes[Index].Chance += Chance;
			return;
		}
	}

	Outcome.Damage.Min = Damage;
	Outcome.Damage.Max = Damage;
	Outcome.Chance = Chance;
	Outcome.bInstantKill = bInstantKill;
	Outcomes.AddItem(Outcome);
}

/**
 * Combines independent damage rolls by adding damage values and multiplying
 * their weights for every pair. An empty distribution acts as the identity.
 *
 * @param Total   Accumulated distribution to update.
 * @param Added   Distribution to combine with the accumulated one.
 */
static function AddIndependentOutcomes(out array<DamageBreakdownOutcome> Total, const out array<DamageBreakdownOutcome> Added)
{
	local DamageBreakdownOutcome A, B;
	local array<DamageBreakdownOutcome> Combined;

	if (Added.Length == 0)
		return;
	if (Total.Length == 0)
	{
		Total = Added;
		return;
	}

	foreach Total(A)
	{
		foreach Added(B)
			AddOutcome(Combined, A.Damage.Min + B.Damage.Min, A.Chance * B.Chance, , A.bInstantKill || B.bInstantKill);
	}
	Total = Combined;
}

/**
 * Combines independent damage distributions within each matching hit type.
 * Normal, critical, and graze results stay separate.
 *
 * @param Total   Accumulated shot outcomes to update.
 * @param Added   Shot outcomes to combine with the accumulated ones.
 */
static function AddShotOutcomes(out ShotDamageOutcomes Total, const out ShotDamageOutcomes Added)
{
	AddIndependentOutcomes(Total.Normal, Added.Normal);
	AddIndependentOutcomes(Total.Crit, Added.Crit);
	AddIndependentOutcomes(Total.Graze, Added.Graze);
}

/**
 * Estimates distributions for preview callbacks that supply only endpoints.
 * Normal and total critical damage are treated as uniform over their ranges.
 * Graze outcomes are derived by scaling each normal outcome.
 *
 * @param MinDamage   Minimum normal damage.
 * @param MaxDamage   Maximum normal damage.
 * @param MinCritBonus   Minimum bonus critical damage.
 * @param MaxCritBonus   Maximum bonus critical damage.
 * @param Outcomes   Output distributions for all three hit types.
 */
static function BuildRangePreview(int MinDamage, int MaxDamage, int MinCritBonus, int MaxCritBonus, out ShotDamageOutcomes Outcomes)
{
	local DamageBreakdownOutcome Outcome;

	`TRACE("OUTCOME_RANGE_FALLBACK: Preview supplies endpoints. Building uniform normal and crit outcomes."
		@ "NormalMin=" @ MinDamage @ "NormalMax=" @ MaxDamage @ "CritBonusMin=" @ MinCritBonus @ "CritBonusMax=" @ MaxCritBonus);
	BuildUniformOutcomes(MinDamage, MaxDamage, Outcomes.Normal);
	BuildUniformOutcomes(MinDamage + MinCritBonus, MaxDamage + MaxCritBonus, Outcomes.Crit);
	Outcomes.Graze.Length = 0;
	foreach Outcomes.Normal(Outcome)
		AddOutcome(Outcomes.Graze, GrazeDamage(Outcome.Damage.Min), Outcome.Chance);
}

/**
 * Applies the game's default graze multiplier and truncates to integer damage.
 *
 * @param Damage   Damage to scale.
 * @return int   Damage after graze scaling.
 */
static function int GrazeDamage(int Damage)
{
	return int(float(Damage) * class'X2Effect_ApplyWeaponDamage'.default.GRAZE_DMG_MULT);
}

/**
 * Computes the weighted mean by dividing the sum of damage times weight by
 * the total weight.
 *
 * @param Outcomes   Damage outcomes for one hit type.
 * @param DebugHitType   Optional label for logging the rolls and their weighted contributions.
 * @return float   Mean damage, or zero when there is no positive total weight.
 */
static function float MeanDamage(const out array<DamageBreakdownOutcome> Outcomes, optional string DebugHitType)
{
	local DamageBreakdownOutcome Outcome;
	local float Sum, Weight, WeightedDamage, Mean;
	local bool bDebug;

	bDebug = DebugHitType != "" && class'EIR_Logger'.default.bEnableDebug;
	foreach Outcomes(Outcome)
	{
		WeightedDamage = Outcome.Chance * Outcome.Damage.Min;
		Sum += WeightedDamage;
		Weight += Outcome.Chance;
		if (bDebug)
		{
			`DEBUG("Expected Damage outcome [" $ DebugHitType $ "]: Damage=" $ Outcome.Damage.Min
				@ "RollChance=" $ (Outcome.Chance * 100.0) $ "%"
				@ "WeightedDamage=" $ Outcome.Damage.Min @ "*" @ Outcome.Chance @ "=" @ WeightedDamage);
		}
	}
	if (Weight <= 0.0)
	{
		if (bDebug)
			`DEBUG("Expected Damage mean [" $ DebugHitType $ "]: No outcome weight. Mean=0");
		return 0.0;
	}

	Mean = Sum / Weight;
	if (bDebug)
		`DEBUG("Expected Damage mean [" $ DebugHitType $ "]: Sum of weighted damage / total roll weight =" @ Sum @ "/" @ Weight @ "=" @ Mean);
	return Mean;
}

/**
 * Divides the weight of all rolls that meet the damage threshold by the
 * total roll weight.
 *
 * @param Outcomes   Damage outcomes for one hit type.
 * @param RequiredDamage   Inclusive damage threshold, such as the target's remaining HP.
 * @param DebugHitType   Optional label for logging which rolls reach the threshold.
 * @return float   Conditional probability as a fraction, or zero for no positive weight.
 */
static function float ChanceToReachDamage(const out array<DamageBreakdownOutcome> Outcomes, float RequiredDamage, optional string DebugHitType)
{
	local DamageBreakdownOutcome Outcome;
	local float Kills, Weight, LethalWeight, LethalChance;
	local bool bDebug, bLethal;

	bDebug = DebugHitType != "" && class'EIR_Logger'.default.bEnableDebug;
	foreach Outcomes(Outcome)
	{
		bLethal = Outcome.bInstantKill || Outcome.Damage.Min >= RequiredDamage;
		LethalWeight = bLethal ? Outcome.Chance : 0.0;
		Weight += Outcome.Chance;
		Kills += LethalWeight;
		if (bDebug)
		{
			`DEBUG("Kill Chance outcome [" $ DebugHitType $ "]: MitigatedDamage=" $ Outcome.Damage.Min
				@ "RollChance=" $ (Outcome.Chance * 100.0) $ "%"
				@ "TargetHP=" $ RequiredDamage @ "Lethal=" $ (bLethal ? "yes" : "no") @ "LethalWeight=" $ LethalWeight
				@ "InstantKill=" $ Outcome.bInstantKill);
		}
	}
	if (Weight <= 0.0)
	{
		if (bDebug)
			`DEBUG("Kill Chance conditional [" $ DebugHitType $ "]: No outcome weight. LethalChance=0%");
		return 0.0;
	}

	LethalChance = Kills / Weight;
	if (bDebug)
	{
		`DEBUG("Kill Chance conditional [" $ DebugHitType $ "]: Lethal roll weight / total roll weight ="
			@ Kills @ "/" @ Weight @ "=" @ (LethalChance * 100.0) $ "%");
	}
	return LethalChance;
}
