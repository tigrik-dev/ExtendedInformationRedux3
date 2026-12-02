/**
 * KillChanceLib
 *
 * Calculates the probability that a shot deals at least the target's
 * remaining HP. The HUD uses armor-mitigated outcome distributions.
 * Range-based helpers are also available for callers that only have endpoints.
 */
class KillChanceLib extends Object dependson(EI_DamagePreviewHelperAPI);

`include(ExtendedInformationRedux3\Src\ExtendedInformationRedux3\EIR_LoggerMacros.uci)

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
 * @return int        Rounded kill percentage, or zero if no target unit is found.
 */
static function int GetKillChanceFromOutcomes(ShotBreakdown Breakdown, const out ShotDamageOutcomes Outcomes, AvailableTarget Target)
{
	local XComGameState_Unit UnitState;
	local float TargetHP, Percentage, HitDamageChance, CritDamageChance, GrazeDamageChance;
	local float HitContribution, CritContribution, GrazeContribution;
	local int RoundedPercentage;

	UnitState = XComGameState_Unit(`XCOMHISTORY.GetGameStateForObjectID(Target.PrimaryTarget.ObjectID));
	if (UnitState == none)
		return 0;

	TargetHP = UnitState.GetCurrentStat(eStat_HP);
	`DEBUG("======== Kill Chance from Mitigated Outcomes ========");
	`DEBUG("Target HP remaining:" @ TargetHP @ "| A roll is lethal when mitigated damage >= target HP.");
	`DEBUG("RollChance is conditional on the hit type. Only lethal rolls contribute to lethal roll weight.");
	HitDamageChance = class'DamageOutcomeLib'.static.ChanceToReachDamage(Outcomes.Normal, TargetHP, "Normal hit");
	CritDamageChance = class'DamageOutcomeLib'.static.ChanceToReachDamage(Outcomes.Crit, TargetHP, "Crit");
	GrazeDamageChance = class'DamageOutcomeLib'.static.ChanceToReachDamage(Outcomes.Graze, TargetHP, "Graze");
	HitContribution = Breakdown.ResultTable[eHit_Success] * HitDamageChance;
	CritContribution = Breakdown.ResultTable[eHit_Crit] * CritDamageChance;
	GrazeContribution = Breakdown.ResultTable[eHit_Graze] * GrazeDamageChance;
	Percentage = HitContribution + CritContribution + GrazeContribution;
	RoundedPercentage = class'PercentageLib'.static.RoundPercentage(Percentage);
	`DEBUG("Normal hit contribution:" @ Breakdown.ResultTable[eHit_Success] $ "%" @ "*" @ HitDamageChance @ "=" @ HitContribution @ "percentage points");
	`DEBUG("Crit contribution:" @ Breakdown.ResultTable[eHit_Crit] $ "%" @ "*" @ CritDamageChance @ "=" @ CritContribution @ "percentage points");
	`DEBUG("Graze contribution:" @ Breakdown.ResultTable[eHit_Graze] $ "%" @ "*" @ GrazeDamageChance @ "=" @ GrazeContribution @ "percentage points");
	`DEBUG("KillChance = HitRollChance*HitDamageChance + CritRollChance*CritDamageChance + GrazeRollChance*GrazeDamageChance");
	`DEBUG("KillChance = (" $ Breakdown.ResultTable[eHit_Success] @ "*" @ HitDamageChance @ ") + (" @ Breakdown.ResultTable[eHit_Crit] @ "*" @ CritDamageChance @ ") + (" @ Breakdown.ResultTable[eHit_Graze] @ "*" @ GrazeDamageChance @ ") =" @ Percentage $ "%");
	`DEBUG("Rounded Kill Chance:" @ RoundedPercentage $ "%");
	`DEBUG("======================================================");
	return RoundedPercentage;
}
