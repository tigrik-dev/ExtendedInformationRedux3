/**
 * KillChanceLib
 *
 * Calculates the probability that a shot deals at least the target's
 * remaining HP. The HUD uses armor-mitigated outcome distributions.
 * Range-based helpers are also available for callers that only have endpoints.
 */
class KillChanceLib extends Object config(ShotHUD) dependson(EI_DamagePreviewHelperAPI, X2Effect_Sustain);

`include(ExtendedInformationRedux3\Src\ExtendedInformationRedux3\EIR_LoggerMacros.uci)

struct SustainPreview
{
	var float TargetHP;
	var int TriggerChance;
	var int OverkillPenalty;
};

var config array<SustainTriggerUnitCheck> SustainLWOverkillPenalties;

/** Reads the target's unused, active Sustain effect and its preview rules. */
static function SustainPreview GetSustainPreview(XComGameState_Unit Target)
{
	local SustainPreview Preview;
	local XComGameState_Effect EffectState;
	local X2Effect_Sustain Effect;
	local UnitValue Used;
	local int Index;

	Preview.TargetHP = Target.GetCurrentStat(eStat_HP);
	if (!Target.IsAbleToAct(true) || (Target.GetUnitValue('SustainUsed', Used) && Used.fValue > 0)
		|| (`CHEATMGR != none && `CHEATMGR.bSkipPreDeathCheckEffects)
		|| class'X2AbilityTemplateManager'.default.PreDeathCheckEffects.Find('Sustain') == INDEX_NONE)
		return Preview;
	EffectState = Target.GetUnitAffectedByEffectState('Sustain');
	if (EffectState == none)
		return Preview;
	Effect = X2Effect_Sustain(EffectState.GetX2Effect());
	if (Effect == none)
		return Preview;

	if (Effect.Class.Name == 'X2Effect_Sustain_LW')
	{
		Preview.TriggerChance = 100;
		Index = default.SustainLWOverkillPenalties.Find('UnitType', Target.GetMyTemplateName());
		if (Index != INDEX_NONE)
			Preview.OverkillPenalty = default.SustainLWOverkillPenalties[Index].PercentChance;
	}
	else if (Effect.Class == class'X2Effect_Sustain')
	{
		Index = class'X2Effect_Sustain'.default.SUSTAINTRIGGERUNITCHECK_ARRAY.Find('UnitType', Target.GetMyTemplateName());
		Preview.TriggerChance = Index == INDEX_NONE ? 100 : Clamp(class'X2Effect_Sustain'.default.SUSTAINTRIGGERUNITCHECK_ARRAY[Index].PercentChance, 0, 100);
	}
	`DEBUG("SUSTAIN_PREVIEW" @ Target.GetMyTemplateName() @ Effect.Class.Name @ "TriggerChance%=" @ Preview.TriggerChance
		@ "PenaltyPerOverkill%=" @ Preview.OverkillPenalty);
	return Preview;
}

/** Returns the probability that Sustain prevents a lethal damage roll from killing. */
static function float ChanceToSustain(const out SustainPreview Preview, int Damage)
{
	return Clamp(int(Preview.TriggerChance - Preview.OverkillPenalty * (Damage - Preview.TargetHP)), 0, 100) / 100.0;
}

/** Sums lethal outcome weights after accounting for the target's chance to Sustain. */
static function float ChanceToKillFromRolls(const out array<DamageBreakdownOutcome> Outcomes,
	const out SustainPreview Preview, string Label)
{
	local DamageBreakdownOutcome Outcome;
	local float Weight, KillWeight, ProcChance;

	if (Preview.TriggerChance == 0)
		return class'DamageOutcomeLib'.static.ChanceToReachDamage(Outcomes, Preview.TargetHP, Label);

	foreach Outcomes(Outcome)
	{
		Weight += Outcome.Chance;
		if (Outcome.bInstantKill)
		{
			KillWeight += Outcome.Chance;
			`DEBUG("REPEATER_KILL" @ Label @ "RollWeight=" @ Outcome.Chance);
			continue;
		}
		if (Outcome.Damage.Min < Preview.TargetHP)
			continue;
		ProcChance = ChanceToSustain(Preview, Outcome.Damage.Min);
		KillWeight += Outcome.Chance * (1.0 - ProcChance);
		`DEBUG("SUSTAIN_ROLL" @ Label @ "Damage=" @ Outcome.Damage.Min @ "Overkill=" @ (Outcome.Damage.Min - Preview.TargetHP)
			@ "RollWeight=" @ Outcome.Chance @ "SustainChance=" @ ProcChance);
	}
	return Weight > 0.0 ? KillWeight / Weight : 0.0;
}

/** Checks the common case where all applicable weapon hits ignore Sustain. */
static function bool BypassesSustain(XComGameState_Ability Ability, optional bool bAdditionalTarget)
{
	local X2AbilityTemplate Template;
	local array<X2Effect> Effects;
	local X2Effect Effect;
	local X2Effect_ApplyWeaponDamage DamageEffect;
	local bool bFoundDamage;

	if (Ability == none)
		return false;
	Template = Ability.GetMyTemplate();
	Effects = bAdditionalTarget ? Template.AbilityMultiTargetEffects : Template.AbilityTargetEffects;
	foreach Effects(Effect)
	{
		DamageEffect = X2Effect_ApplyWeaponDamage(Effect);
		if (DamageEffect == none || !DamageEffect.bApplyOnHit)
			continue;
		if (!DamageEffect.bBypassSustainEffects)
			return false;
		bFoundDamage = true;
	}
	return bFoundDamage;
}

static function int GetKillChance(ShotBreakdown kBreakdown, DamageBreakdown NormalDamage, DamageBreakdown CritDamage, AvailableTarget kTarget)
{
	local int Result;
	local float KillChance;

	`TRACE_ENTRY("");

	KillChance = GetKillChanceFloat(kBreakdown, NormalDamage, CritDamage, kTarget);
	Result = class'PercentageLib'.static.RoundPercentage(KillChance * 100);

	`TRACE_EXIT("Return:" @ Result);
	return Result;
}

static function float GetKillChanceFloat(ShotBreakdown kBreakdown, DamageBreakdown NormalDamage, DamageBreakdown CritDamage, AvailableTarget kTarget)
{
	local float Result, pCrit, pHit, pGraze, TargetHP, HitKillChance, CritKillChance, GrazeKillChance;
	local int CritChance, HitChance, GrazeChance, MissChance;
	local XComGameStateHistory History;
	local XComGameState_Unit TargetUnit;

	`TRACE_ENTRY("");

	History = `XCOMHISTORY;
    TargetUnit = XComGameState_Unit(History.GetGameStateForObjectID(kTarget.PrimaryTarget.ObjectID));

    if (TargetUnit == none)
    {
		`ERROR("TargetUnit == none");
        `TRACE_EXIT("Return: 0.0");
        return 0.0;
    }

	TargetHP		= TargetUnit.GetCurrentStat(eStat_HP);
	CritChance		= kBreakdown.ResultTable[eHit_Crit];
    HitChance		= kBreakdown.ResultTable[eHit_Success];
    GrazeChance		= kBreakdown.ResultTable[eHit_Graze];
    MissChance		= kBreakdown.ResultTable[eHit_Miss];

    pCrit			= float(CritChance)  / 100.0;
    pHit			= float(HitChance)   / 100.0;
    pGraze			= float(GrazeChance) / 100.0;

	HitKillChance	= GetDamageKillProbability(NormalDamage.Min, NormalDamage.Max, TargetHP);
	CritKillChance	= GetDamageKillProbability(NormalDamage.Min + CritDamage.Min, NormalDamage.Max + CritDamage.Max, TargetHP);
	GrazeKillChance = GetGrazeKillProbability(NormalDamage.Min, NormalDamage.Max, TargetHP);
	
	Result =
          pHit   * HitKillChance
        + pCrit  * CritKillChance
        + pGraze * GrazeKillChance;

    `DEBUG("======== Kill Chance ========");

    `DEBUG("TargetHP:" @ TargetHP);

    `DEBUG("NormalDamage.Min:" @ NormalDamage.Min);
    `DEBUG("NormalDamage.Max:" @ NormalDamage.Max);

    `DEBUG("CritDamage.Min:" @ CritDamage.Min);
    `DEBUG("CritDamage.Max:" @ CritDamage.Max);

    `DEBUG("HitChance:" @ HitChance);
    `DEBUG("CritChance:" @ CritChance);
    `DEBUG("GrazeChance:" @ GrazeChance);
    `DEBUG("MissChance:" @ MissChance);

    `DEBUG("pHit:" @ pHit);
    `DEBUG("pCrit:" @ pCrit);
    `DEBUG("pGraze:" @ pGraze);

    `DEBUG("HitKillChance:" @ HitKillChance);
    `DEBUG("CritKillChance:" @ CritKillChance);
    `DEBUG("GrazeKillChance:" @ GrazeKillChance);

    `DEBUG("KillChance = (pHit * HitKillChance) + (pCrit * CritKillChance) + (pGraze * GrazeKillChance)");

    `DEBUG("KillChance = (" $ pHit @ "*" @ HitKillChance $") + (" $ pCrit @ "*" @ CritKillChance $") + (" $ pGraze @ "*" @ GrazeKillChance $")");

    `DEBUG("KillChance RAW:" @ Result);
    `DEBUG("=============================");

    `TRACE_EXIT("Return:" @ Result);
    return Result;
}

/**
 * Calculates probability that a damage roll kills a target.
 *
 * @param MinDamage   Minimum damage roll
 * @param MaxDamage   Maximum damage roll
 * @param TargetHP    Current target HP
 *
 * @return float      Probability from 0.0 to 1.0
 */
static function float GetDamageKillProbability(int MinDamage, int MaxDamage, int TargetHP)
{
    local int Damage;
    local int KillRolls;
    local int TotalRolls;
    local float Result;

    `TRACE_ENTRY("MinDamage:" @ MinDamage $ ", MaxDamage:" @ MaxDamage $ ", TargetHP:" @ TargetHP);

    KillRolls = 0;
    TotalRolls = 0;

    for (Damage = MinDamage; Damage <= MaxDamage; Damage++)
    {
        if (Damage >= TargetHP) KillRolls++;

        TotalRolls++;
    }

    if (TotalRolls == 0)
    {
        `TRACE_EXIT("Return: 0.0 (TotalRolls == 0)");
        return 0.0;
    }

    Result = float(KillRolls) / float(TotalRolls);

    `DEBUG("DamageKillProbability = KillRolls / TotalRolls");
    `DEBUG("DamageKillProbability =" @ KillRolls @ "/" @ TotalRolls);
    `DEBUG("DamageKillProbability:" @ Result);

    `TRACE_EXIT("Return:" @ Result);
    return Result;
}

/**
 * Calculates probability that a graze damage roll kills a target.
 * Graze damage uses floor(damage * 0.5).
 *
 * @param MinDamage   Minimum base damage roll
 * @param MaxDamage   Maximum base damage roll
 * @param TargetHP    Current target HP
 *
 * @return float      Probability from 0.0 to 1.0
 */
static function float GetGrazeKillProbability(int MinDamage, int MaxDamage, int TargetHP)
{
    local int Damage;
    local int GrazeDamage;
    local int KillRolls;
    local int TotalRolls;
    local float Result;

    `TRACE_ENTRY("MinDamage:" @ MinDamage $ ", MaxDamage:" @ MaxDamage $ ", TargetHP:" @ TargetHP);

    KillRolls = 0;
    TotalRolls = 0;

    for (Damage = MinDamage; Damage <= MaxDamage; Damage++)
    {
        GrazeDamage = int(Damage * 0.5);

        if (GrazeDamage >= TargetHP) KillRolls++;

        TotalRolls++;
    }

    if (TotalRolls == 0)
    {
        `TRACE_EXIT("Return:0.0 (TotalRolls == 0)");
        return 0.0;
    }

    Result = float(KillRolls) / float(TotalRolls);

    `DEBUG("GrazeKillProbability = KillRolls / TotalRolls");
    `DEBUG("GrazeKillProbability =" @ KillRolls @ "/" @ TotalRolls);
    `DEBUG("GrazeKillProbability:" @ Result);

    `TRACE_EXIT("Return:" @ Result);
    return Result;
}

/**
 * Calculates Kill Chance from the preview's armor-mitigated rolls.
 * For each hit type, sums the probability of dealing at least the unit's
 * current HP and weights it by that hit type's shot probability.
 *
 * @param Breakdown   Shot result probabilities as percentages.
 * @param Outcomes    Armor-mitigated normal, critical, and graze distributions.
 * @param Target      Target whose primary unit supplies the HP threshold.
 * @param ActivationChance   Probability that the damaging strike takes place.
 * @return int        Rounded kill percentage, or zero if no target unit is found.
 */
static function int GetKillChanceFromOutcomes(ShotBreakdown Breakdown, const out ShotDamageOutcomes Outcomes, AvailableTarget Target,
	optional float ActivationChance = 1.0, optional XComGameState_Ability Ability)
{
	local XComGameState_Unit UnitState;
	local SustainPreview Sustain;
	local float TargetHP, Percentage, HitDamageChance, CritDamageChance, GrazeDamageChance;
	local float HitContribution, CritContribution, GrazeContribution;
	local int RoundedPercentage;

	UnitState = XComGameState_Unit(`XCOMHISTORY.GetGameStateForObjectID(Target.PrimaryTarget.ObjectID));
	if (UnitState == none)
		return 0;

	TargetHP = UnitState.GetCurrentStat(eStat_HP);
	Sustain = GetSustainPreview(UnitState);
	if (Sustain.TriggerChance > 0 && BypassesSustain(Ability))
		Sustain.TriggerChance = 0;
	`DEBUG("======== Kill Chance from Mitigated Outcomes ========");
	`DEBUG("Target HP remaining:" @ TargetHP @ "| A roll is lethal when mitigated damage >= target HP.");
	`DEBUG("RollChance is conditional on the hit type. Only lethal rolls contribute to lethal roll weight.");
	HitDamageChance = ChanceToKillFromRolls(Outcomes.Normal, Sustain, "Normal hit");
	CritDamageChance = ChanceToKillFromRolls(Outcomes.Crit, Sustain, "Crit");
	if (Breakdown.ResultTable[eHit_Graze] > 0)
		GrazeDamageChance = ChanceToKillFromRolls(Outcomes.Graze, Sustain, "Graze");
	HitContribution = Breakdown.ResultTable[eHit_Success] * HitDamageChance;
	CritContribution = Breakdown.ResultTable[eHit_Crit] * CritDamageChance;
	GrazeContribution = Breakdown.ResultTable[eHit_Graze] * GrazeDamageChance;
	Percentage = HitContribution + CritContribution + GrazeContribution;
	`DEBUG("Normal hit contribution:" @ Breakdown.ResultTable[eHit_Success] $ "%" @ "*" @ HitDamageChance @ "=" @ HitContribution @ "percentage points");
	`DEBUG("Crit contribution:" @ Breakdown.ResultTable[eHit_Crit] $ "%" @ "*" @ CritDamageChance @ "=" @ CritContribution @ "percentage points");
	`DEBUG("Graze contribution:" @ Breakdown.ResultTable[eHit_Graze] $ "%" @ "*" @ GrazeDamageChance @ "=" @ GrazeContribution @ "percentage points");
	`DEBUG("KillChance = HitRollChance*HitDamageChance + CritRollChance*CritDamageChance + GrazeRollChance*GrazeDamageChance");
	`DEBUG("KillChance = (" $ Breakdown.ResultTable[eHit_Success] @ "*" @ HitDamageChance @ ") + (" @ Breakdown.ResultTable[eHit_Crit] @ "*" @ CritDamageChance @ ") + (" @ Breakdown.ResultTable[eHit_Graze] @ "*" @ GrazeDamageChance @ ") =" @ Percentage $ "%");
	if (ActivationChance < 1.0)
	{
		`DEBUG("Kill Chance including chance to reach strike =" @ Percentage $ "%" @ "*" @ ActivationChance @ "=" @ (Percentage * ActivationChance) $ "%");
		Percentage *= ActivationChance;
	}
	RoundedPercentage = class'PercentageLib'.static.RoundPercentage(Percentage);
	`DEBUG("Rounded Kill Chance:" @ RoundedPercentage $ "%");
	`DEBUG("======================================================");
	return RoundedPercentage;
}
