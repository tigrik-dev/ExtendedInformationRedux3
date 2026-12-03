/**
 * Calculates shot HUD metrics for a sequence of separately activated attacks
 * against one living target. Each strike has its own hit table and weapon roll.
 */
class MultiStrikeDamageLib extends Object dependson(EI_DamagePreviewHelperAPI, X2GameRuleset, X2TacticalGameRulesetDataStructures);

`include(ExtendedInformationRedux3\Src\ExtendedInformationRedux3\EIR_LoggerMacros.uci)

enum EFollowUpTrigger
{
	eFollowUp_None,
	eFollowUp_OnActivation,
	eFollowUp_OnHit
};

/** Holds one attack and the trigger condition connecting it to the previous attack. */
struct SequenceStrike
{
	var XComGameState_Ability Ability;
	var EFollowUpTrigger Trigger;
};

/**
 * Matches the previous attack's event to a supported original-target listener.
 * ChainShotListener requires the previous result to count as a hit.
 */
private static function EFollowUpTrigger GetFollowUpTrigger(X2AbilityTemplate Candidate, X2AbilityTemplate Previous)
{
	local X2AbilityTrigger Trigger;
	local X2AbilityTrigger_EventListener Listener;
	local AbilityEventListener OriginalTarget, ChainShot;

	OriginalTarget.EventFn = class'XComGameState_Ability'.static.AbilityTriggerEventListener_OriginalTarget;
	ChainShot.EventFn = class'XComGameState_Ability'.static.ChainShotListener;
	foreach Candidate.AbilityTriggers(Trigger)
	{
		Listener = X2AbilityTrigger_EventListener(Trigger);
		if (Listener == none || Listener.ListenerData.Filter != eFilter_Unit
			|| Previous.PostActivationEvents.Find(Listener.ListenerData.EventID) == INDEX_NONE)
			continue;
		if (Listener.ListenerData.EventFn == ChainShot.EventFn)
			return eFollowUp_OnHit;
		if (Listener.ListenerData.EventFn == OriginalTarget.EventFn)
			return eFollowUp_OnActivation;
	}
	return eFollowUp_None;
}

/**
 * Follows the chain of granted attacks on the same weapon. A root may grant
 * all follow-ups together, or each strike may grant its own successor.
 * @return True for a linear chain containing at least two attack abilities.
 */
private static function bool FindStrikes(XComGameState_Ability First, XComGameState_Unit Shooter, out array<SequenceStrike> Strikes)
{
	local SequenceStrike Strike, NextStrike;
	local XComGameState_Ability Candidate;
	local X2AbilityTemplate Template;
	local array<name> Granted;
	local name AbilityName;
	local StateObjectReference AbilityRef;
	local EFollowUpTrigger CandidateTrigger;

	Strike.Ability = First;
	while (Strike.Ability != none)
	{
		Strikes.AddItem(Strike);
		Template = Strike.Ability.GetMyTemplate();
		if (Template.PostActivationEvents.Length == 0)
			break;
		foreach Template.AdditionalAbilities(AbilityName)
		{
			if (Granted.Find(AbilityName) == INDEX_NONE)
				Granted.AddItem(AbilityName);
		}
		NextStrike.Ability = none;
		foreach Granted(AbilityName)
		{
			AbilityRef = Shooter.FindAbility(AbilityName, First.SourceWeapon);
			if (AbilityRef.ObjectID == 0)
				continue;
			Candidate = XComGameState_Ability(`XCOMHISTORY.GetGameStateForObjectID(AbilityRef.ObjectID));
			if (Candidate == none || Candidate.GetMyTemplate().AbilityToHitCalc == none)
				continue;
			CandidateTrigger = GetFollowUpTrigger(Candidate.GetMyTemplate(), Template);
			if (CandidateTrigger == eFollowUp_None)
				continue;
			if (NextStrike.Ability != none || Strikes.Find('Ability', Candidate) != INDEX_NONE)
				return false;
			NextStrike.Ability = Candidate;
			NextStrike.Trigger = CandidateTrigger;
		}
		Strike = NextStrike;
	}
	return Strikes.Length > 1;
}

/** Adds the probability of each damage roll multiplied by its hit-type probability. */
private static function AddHitType(out array<DamageBreakdownOutcome> Mixed, const out array<DamageBreakdownOutcome> Rolls, int Percent)
{
	local DamageBreakdownOutcome Roll;

	foreach Rolls(Roll)
		class'DamageOutcomeLib'.static.AddOutcome(Mixed, Roll.Damage.Min, Roll.Chance * Percent / 100.0);
}

/**
 * Builds one attack's display distribution and its mitigated damage on hit.
 * The mitigated hits keep their original weights so a caller can send the
 * remaining probability to either the next strike or the end of the chain.
 * @return False when the ability does not expose a usable weapon damage roll.
 */
private static function bool GetStrikeDamage(XComGameState_Ability Strike, AvailableTarget Target, ShotBreakdown Breakdown,
	out array<DamageBreakdownOutcome> Display, out array<DamageBreakdownOutcome> MitigatedHits, out float MissChance)
{
	local DamageBreakdown Normal, Crit, NormalArmor, CritArmor;
	local ShotDamageOutcomes DisplayRolls, MitigatedRolls;
	local int AllowsShield, HitPct, CritPct, GrazePct, MissPct;

	class'DamagePreviewLib'.static.NormalAbilityDamagePreviewWithOutcomes(Strike, Target.PrimaryTarget, Normal, Crit, AllowsShield,
		NormalArmor, CritArmor, DisplayRolls, MitigatedRolls, true);
	if (DisplayRolls.Normal.Length == 0 || MitigatedRolls.Normal.Length == 0)
		return false;

	HitPct = Breakdown.ResultTable[eHit_Success];
	CritPct = Breakdown.ResultTable[eHit_Crit];
	GrazePct = Breakdown.ResultTable[eHit_Graze];
	MissPct = 100 - HitPct - CritPct - GrazePct;
	if (Min(Min(HitPct, CritPct), Min(GrazePct, MissPct)) < 0)
		return false;
	`DEBUG("MULTISTRIKE_ROLL" @ Strike.GetMyTemplateName() @ "Normal%=" @ HitPct @ "Crit%=" @ CritPct @ "Graze%=" @ GrazePct @ "ZeroDamage%=" @ MissPct);
	Display.Length = 0;
	MitigatedHits.Length = 0;
	AddHitType(Display, DisplayRolls.Normal, HitPct);
	AddHitType(Display, DisplayRolls.Crit, CritPct);
	AddHitType(Display, DisplayRolls.Graze, GrazePct);
	AddHitType(MitigatedHits, MitigatedRolls.Normal, HitPct);
	AddHitType(MitigatedHits, MitigatedRolls.Crit, CritPct);
	AddHitType(MitigatedHits, MitigatedRolls.Graze, GrazePct);
	MissChance = MissPct / 100.0;
	class'DamageOutcomeLib'.static.AddOutcome(Display, 0, MissChance);
	return true;
}

/**
 * Computes sequence metrics for the current target. Expected damage assumes
 * unlimited HP and weights each strike by the chance of getting to fire it.
 * Kill chance uses the final damage distribution after mitigation.
 *
 * @param FirstBreakdown  Hit table already calculated by the HUD for the opener.
 * @param ExpectedDamage  Expected display damage across the full sequence.
 * @param KillChance      Rounded chance of reaching the target's remaining HP.
 * @return True when sequence metrics are available for both HUD displays.
 */
static function bool TryGetSequenceMetrics(XComGameState_Ability First, XComGameState_Unit Shooter, AvailableTarget Target,
	ShotBreakdown FirstBreakdown, out float ExpectedDamage, out int KillChance)
{
	local XComGameState_Unit Victim;
	local array<SequenceStrike> Strikes;
	local XComGameState_Ability Strike;
	local ShotBreakdown Breakdown, EmptyBreakdown;
	local AvailableTarget FollowUpTarget;
	local array<DamageBreakdownOutcome> Display, MitigatedHits, Continuing, Stopped, Total;
	local DamageBreakdownOutcome Outcome;
	local int StrikeIndex;
	local bool bNextRequiresHit;
	local float TargetHP, StrikeMean, Expected, MissChance, StrikeChance, Contribution;

	if (First.GetMyTemplate().AdditionalAbilities.Length == 0 || First.GetMyTemplate().PostActivationEvents.Length == 0
		|| Target.PrimaryTarget.ObjectID == 0 || !FindStrikes(First, Shooter, Strikes))
		return false;
	Victim = XComGameState_Unit(`XCOMHISTORY.GetGameStateForObjectID(Target.PrimaryTarget.ObjectID));
	if (Victim == none || !Victim.IsAlive())
		return false;

	// Both supported listeners forward the opener's primary target when their
	// event fires. The follow-up can be absent from the pre-shot action cache.
	FollowUpTarget.PrimaryTarget = Target.PrimaryTarget;
	TargetHP = Victim.GetCurrentStat(eStat_HP);
	StrikeChance = 1.0;
	class'DamageOutcomeLib'.static.AddOutcome(Continuing, 0, 1.0);
	for (StrikeIndex = 0; StrikeIndex < Strikes.Length && Continuing.Length > 0; ++StrikeIndex)
	{
		Strike = Strikes[StrikeIndex].Ability;
		if (Strike == First)
		{
			Breakdown = FirstBreakdown;
		}
		else
		{
			Breakdown = EmptyBreakdown;
			class'HitCalcLib'.static.GetShotBreakdownDiffAdjust(Strike, FollowUpTarget, Breakdown);
		}
		if (!GetStrikeDamage(Strike, Target, Breakdown, Display, MitigatedHits, MissChance))
			return false;
		StrikeMean = class'DamageOutcomeLib'.static.MeanDamage(Display, string(Strike.GetMyTemplateName()));
		Contribution = StrikeChance * StrikeMean;
		Expected += Contribution;
		bNextRequiresHit = StrikeIndex + 1 < Strikes.Length && Strikes[StrikeIndex + 1].Trigger == eFollowUp_OnHit;
		`DEBUG("MULTISTRIKE_TOTAL" @ Strike.GetMyTemplateName() @ "ChanceToReachStrike=" @ StrikeChance
			@ "StrikeMean=" @ StrikeMean @ "Contribution=" @ Contribution @ "CumulativeExpected=" @ Expected
			@ "NextStrikeRequiresHit=" @ bNextRequiresHit);

		if (bNextRequiresHit)
		{
			// A miss ends the chain and preserves the damage from earlier strikes.
			foreach Continuing(Outcome)
				class'DamageOutcomeLib'.static.AddOutcome(Stopped, Outcome.Damage.Min, Outcome.Chance * MissChance);
			StrikeChance *= 1.0 - MissChance;
		}
		else
			class'DamageOutcomeLib'.static.AddOutcome(MitigatedHits, 0, MissChance);

		if (MitigatedHits.Length == 0)
			Continuing.Length = 0;
		else
			class'DamageOutcomeLib'.static.AddIndependentOutcomes(Continuing, MitigatedHits);
	}

	Total = Stopped;
	foreach Continuing(Outcome)
		class'DamageOutcomeLib'.static.AddOutcome(Total, Outcome.Damage.Min, Outcome.Chance);
	ExpectedDamage = Expected;
	KillChance = class'PercentageLib'.static.RoundPercentage(100.0 *
		class'DamageOutcomeLib'.static.ChanceToReachDamage(Total, TargetHP, string(First.GetMyTemplateName()) $ " full sequence"));
	return true;
}
