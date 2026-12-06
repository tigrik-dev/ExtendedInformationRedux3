/**
 * Calculates shot HUD metrics for a sequence of separately activated attacks
 * against one living target. Each strike has its own hit table and weapon roll.
 */
class MultiStrikeDamageLib extends Object dependson(EI_DamagePreviewHelperAPI, X2GameRuleset, X2TacticalGameRulesetDataStructures, KillChanceLib);

`include(ExtendedInformationRedux3\Src\ExtendedInformationRedux3\EIR_LoggerMacros.uci)

enum EFollowUpTrigger
{
	eFollowUp_None,
	eFollowUp_OnActivation,
	eFollowUp_OnHit,
	eFollowUp_UntilEmpty
};

/** Holds one attack and the trigger condition connecting it to the previous attack. */
struct SequenceStrike
{
	var XComGameState_Ability Ability;
	var EFollowUpTrigger Trigger;
};

struct SequenceSustain
{
	var SustainPreview Rules;
	var float KillWeight;
	var float PendingStasisWeight;
	var float ProtectedWeight;
};

/**
 * Matches the previous attack's event to a supported original-target listener.
 * ChainShotListener requires the previous result to count as a hit.
 */
private static function EFollowUpTrigger GetFollowUpTrigger(X2AbilityTemplate Candidate, X2AbilityTemplate Previous)
{
	local X2AbilityTrigger Trigger;
	local X2AbilityTrigger_EventListener Listener;
	local AbilityEventListener OriginalTarget, ChainShot, SoulReaper;

	OriginalTarget.EventFn = class'XComGameState_Ability'.static.AbilityTriggerEventListener_OriginalTarget;
	ChainShot.EventFn = class'XComGameState_Ability'.static.ChainShotListener;
	SoulReaper.EventFn = class'XComGameState_Ability'.static.SoulReaperListener;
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
		if (Listener.ListenerData.EventFn == SoulReaper.EventFn)
			return eFollowUp_UntilEmpty;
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
			if (CandidateTrigger == eFollowUp_None || CandidateTrigger == eFollowUp_UntilEmpty)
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
private static function AddHitType(out array<DamageBreakdownOutcome> Mixed, const out array<DamageBreakdownOutcome> Rolls, float Percent)
{
	local DamageBreakdownOutcome Roll;

	foreach Rolls(Roll)
		class'DamageOutcomeLib'.static.AddOutcome(Mixed, Roll.Damage.Min, Roll.Chance * Percent / 100.0, , Roll.bInstantKill);
}

/**
 * Builds one attack's display distribution and its mitigated damage on hit.
 * The mitigated hits keep their original weights so a caller can send the
 * remaining probability to either the next strike or the end of the chain.
 * @return False when the ability does not expose a usable weapon damage roll.
 */
private static function bool GetStrikeDamage(XComGameState_Ability Strike, AvailableTarget Target, ShotBreakdown Breakdown,
	out array<DamageBreakdownOutcome> Display, out array<DamageBreakdownOutcome> MitigatedHits, out float MissChance,
	optional bool bSingleStrike, optional bool bAdditionalTarget, optional XComGameState_Unit PreviewAttacker,
	optional X2Effect_Persistent PreviewAttackerEffect, optional int PreviewHitChance)
{
	local DamageBreakdown Normal, Crit, NormalArmor, CritArmor;
	local ShotDamageOutcomes DisplayRolls, MitigatedRolls;
	local int AllowsShield;
	local float HitPct, CritPct, GrazePct, MissPct, DamageChance;

	class'DamagePreviewLib'.static.NormalAbilityDamagePreviewWithOutcomes(Strike, Target.PrimaryTarget, Normal, Crit, AllowsShield,
		NormalArmor, CritArmor, DisplayRolls, MitigatedRolls, true, bSingleStrike, bAdditionalTarget,
		PreviewAttacker, PreviewAttackerEffect, PreviewHitChance);
	if (DisplayRolls.Normal.Length == 0 || MitigatedRolls.Normal.Length == 0)
	{
		if (!bSingleStrike)
			return false;
		class'DamageOutcomeLib'.static.BuildRangePreview(0, 0, 0, 0, DisplayRolls);
		MitigatedRolls = DisplayRolls;
	}

	DamageChance = class'HitCalcLib'.static.PrepareDamageRolls(Strike, Target.PrimaryTarget, Breakdown, bAdditionalTarget);
	HitPct = Breakdown.ResultTable[eHit_Success] * DamageChance;
	CritPct = Breakdown.ResultTable[eHit_Crit] * DamageChance;
	GrazePct = Breakdown.ResultTable[eHit_Graze] * DamageChance;
	MissPct = 100.0 - HitPct - CritPct - GrazePct;
	if (FMin(FMin(HitPct, CritPct), FMin(GrazePct, MissPct)) < 0)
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

/** Finds the event-triggered follow-up that repeats until the magazine is empty. */
private static function XComGameState_Ability FindAmmoFollowUp(XComGameState_Ability First, XComGameState_Unit Shooter)
{
	local name AbilityName;
	local X2AbilityTemplate Template;
	local StateObjectReference AbilityRef;
	local XComGameState_Ability FollowUp;

	Template = First.GetMyTemplate();
	if (Template.PostActivationEvents.Length == 0)
		return none;
	foreach Template.AdditionalAbilities(AbilityName)
	{
		AbilityRef = Shooter.FindAbility(AbilityName, First.SourceWeapon);
		if (AbilityRef.ObjectID == 0)
			continue;
		FollowUp = XComGameState_Ability(`XCOMHISTORY.GetGameStateForObjectID(AbilityRef.ObjectID));
		if (FollowUp != none && GetFollowUpTrigger(FollowUp.GetMyTemplate(), Template) == eFollowUp_UntilEmpty
			&& GetFollowUpTrigger(FollowUp.GetMyTemplate(), FollowUp.GetMyTemplate()) == eFollowUp_UntilEmpty)
			return FollowUp;
	}
	return none;
}

/** Gets the aim penalty from LWOTC's effect using a preview copy of the attacker. */
private static function int GetAmmoSequenceAimPenalty(X2Effect_Persistent Effect, XComGameState_Effect EffectState,
	XComGameState_Unit Attacker, XComGameState_Unit Victim, XComGameState_Ability Ability,
	X2AbilityToHitCalc_StandardAim Aim)
{
	local array<ShotModifierInfo> Modifiers;
	local ShotModifierInfo Modifier;
	local int AimPenalty;

	if (Effect != none)
	{
		Effect.GetToHitModifiers(EffectState, Attacker, Victim, Ability, Aim.Class, false, false, false, Modifiers);
		foreach Modifiers(Modifier)
			if (Modifier.ModType == eHit_Success)
				AimPenalty += Modifier.Value;
	}
	return AimPenalty;
}

/**
 * Evaluates Banish and abilities using its repeating, one-ammo follow-up.
 * Measures the full magazine against the selected target. LWOTC's Banish
 * effect reads the shot counter from a temporary copy of the attacker.
 */
private static function bool TryGetAmmoSequenceMetrics(XComGameState_Ability First, XComGameState_Unit Shooter,
	AvailableTarget Target, ShotBreakdown FirstBreakdown, out float ExpectedDamage, out int KillChance)
{
	local XComGameStateHistory History;
	local XComGameState PreviewState;
	local XComGameState_Ability FollowUp;
	local XComGameState_Item Weapon;
	local X2AbilityTemplate FirstTemplate;
	local XComGameState_Unit Victim, PreviewAttacker;
	local XComGameState_Effect EffectState, ActivePenalty;
	local StateObjectReference EffectRef;
	local X2Effect Effect;
	local X2Effect_Persistent Penalty, PreviewAttackerEffect;
	local X2AbilityToHitCalc_StandardAim Aim, PreviewAim;
	local class<X2AbilityToHitCalc_StandardAim> AimClass;
	local ShotBreakdown Breakdown, EmptyBreakdown;
	local array<DamageBreakdownOutcome> Display, MitigatedHits, Continuing, Stopped;
	local SequenceSustain Sustain;
	local float MissChance, ShotMean, Expected, Lethal, StrikeChance;
	local int ShotIndex, LiveAimPenalty, HitChance;

	FollowUp = FindAmmoFollowUp(First, Shooter);
	if (FollowUp == none || Target.PrimaryTarget.ObjectID == 0)
		return false;
	Aim = X2AbilityToHitCalc_StandardAim(FollowUp.GetMyTemplate().AbilityToHitCalc);
	Weapon = First.GetSourceWeapon();
	History = `XCOMHISTORY;
	Victim = XComGameState_Unit(History.GetGameStateForObjectID(Target.PrimaryTarget.ObjectID));
	if (Aim == none || Weapon == none || Weapon.HasInfiniteAmmo() || Weapon.Ammo < 2 || Victim == none || !Victim.IsAlive())
		return false;
	if (!GetStrikeDamage(First, Target, FirstBreakdown, Display, MitigatedHits, MissChance))
		return false;
	Expected = class'DamageOutcomeLib'.static.MeanDamage(Display, "Magazine opener");
	`DEBUG("AMMO_SEQUENCE_SHOT" @ First.GetMyTemplateName() @ "Shot=1" @ "Mean=" @ Expected);
	Sustain.Rules = class'KillChanceLib'.static.GetSustainPreview(Victim);
	StrikeChance = 1.0;
	class'DamageOutcomeLib'.static.AddOutcome(Continuing, 0, 1.0);
	AddStrikeToSequence(Continuing, Stopped, MitigatedHits, MissChance, false, StrikeChance, Sustain, First);

	FirstTemplate = First.GetMyTemplate();
	foreach FirstTemplate.AbilityShooterEffects(Effect)
		if (Effect != none && Effect.IsA('X2Effect_BanishHitMod'))
			Penalty = X2Effect_Persistent(Effect);
	if (Penalty != none)
	{
		foreach Shooter.AffectedByEffects(EffectRef)
		{
			EffectState = XComGameState_Effect(History.GetGameStateForObjectID(EffectRef.ObjectID));
			if (EffectState == none)
				continue;
			Effect = EffectState.GetX2Effect();
			if (Effect != none && Effect.IsA('X2Effect_BanishHitMod'))
			{
				ActivePenalty = EffectState;
				Penalty = X2Effect_Persistent(Effect);
				break;
			}
		}
		if (ActivePenalty == none)
			PreviewAttackerEffect = Penalty;
		else
			LiveAimPenalty = GetAmmoSequenceAimPenalty(Penalty, ActivePenalty, Shooter, Victim, FollowUp, Aim);

		PreviewState = class'XComGameStateContext_ChangeContainer'.static.CreateChangeState("Magazine damage preview");
		PreviewAttacker = XComGameState_Unit(PreviewState.ModifyStateObject(Shooter.Class, Shooter.ObjectID));
		AimClass = Aim.Class;
		PreviewAim = new AimClass(Aim);
	}
	for (ShotIndex = 1; ShotIndex < Weapon.Ammo; ++ShotIndex)
	{
		if (PreviewAttacker != none)
		{
			PreviewAttacker.SetUnitFloatValue('BanishFiredTimes', ShotIndex);
			PreviewAim.BuiltInHitMod = Aim.BuiltInHitMod
				+ GetAmmoSequenceAimPenalty(Penalty, ActivePenalty, PreviewAttacker, Victim, FollowUp, Aim) - LiveAimPenalty;
		}
		Breakdown = EmptyBreakdown;
		HitChance = class'HitCalcLib'.static.GetShotBreakdownDiffAdjust(FollowUp, Target, Breakdown, , PreviewAim);
		if (!GetStrikeDamage(FollowUp, Target, Breakdown, Display, MitigatedHits, MissChance, true, false,
			PreviewAttacker, PreviewAttackerEffect, HitChance))
			break;
		ShotMean = class'DamageOutcomeLib'.static.MeanDamage(Display, "Magazine follow-up");
		Expected += ShotMean;
		AddStrikeToSequence(Continuing, Stopped, MitigatedHits, MissChance, false, StrikeChance, Sustain, FollowUp);
		`DEBUG("AMMO_SEQUENCE_SHOT" @ First.GetMyTemplateName() @ "Shot=" @ (ShotIndex + 1) @ "Mean=" @ ShotMean);
	}
	if (PreviewState != none)
		History.CleanupPendingGameState(PreviewState);
	if (ShotIndex < Weapon.Ammo)
		return false;
	Lethal = GetSequenceLethalChance(Continuing, Stopped, Sustain, string(First.GetMyTemplateName()) $ " full magazine");
	ExpectedDamage = Expected;
	KillChance = class'PercentageLib'.static.RoundPercentage(100.0 * Lethal);
	`DEBUG("AMMO_SEQUENCE_TOTAL" @ First.GetMyTemplateName() @ "Ammo=" @ Weapon.Ammo @ "ExpectedDamage=" @ Expected @ "KillChance%=" @ (100.0 * Lethal));
	return true;
}

/**
 * Computes the damage of a standard-aim burst against the selected target.
 * The primary target and each repeated additional target get separate rolls.
 * Additional shots use the multi-target effects and the same target's hit table.
 */
static function bool TryGetBurstMetrics(XComGameState_Ability Ability, AvailableTarget Target, ShotBreakdown Breakdown,
	out float ExpectedDamage, out int KillChance)
{
	local X2AbilityTemplate Template;
	local X2AbilityToHitCalc_StandardAim Aim;
	local XComGameState_Unit Victim;
	local StateObjectReference AdditionalTarget;
	local array<DamageBreakdownOutcome> Display, MitigatedHits, Continuing, Stopped;
	local SequenceSustain Sustain;
	local int ExtraShots, ShotIndex;
	local float MissChance, StrikeChance, PrimaryMean, ExtraMean, Lethal;

	Template = Ability.GetMyTemplate();
	if (X2AbilityMultiTarget_BurstFire(Template.AbilityMultiTargetStyle) == none || Target.PrimaryTarget.ObjectID == 0)
		return false;
	Aim = X2AbilityToHitCalc_StandardAim(Template.AbilityToHitCalc);
	if (Aim == none || Aim.bMultiTargetOnly)
		return false;
	Victim = XComGameState_Unit(`XCOMHISTORY.GetGameStateForObjectID(Target.PrimaryTarget.ObjectID));
	if (Victim == none || !Victim.IsAlive())
		return false;
	foreach Target.AdditionalTargets(AdditionalTarget)
	{
		if (AdditionalTarget.ObjectID != Target.PrimaryTarget.ObjectID)
			return false;
		++ExtraShots;
	}

	if (!GetStrikeDamage(Ability, Target, Breakdown, Display, MitigatedHits, MissChance, true))
		return false;
	PrimaryMean = class'DamageOutcomeLib'.static.MeanDamage(Display, "Burst opener");
	Sustain.Rules = class'KillChanceLib'.static.GetSustainPreview(Victim);
	StrikeChance = 1.0;
	class'DamageOutcomeLib'.static.AddOutcome(Continuing, 0, 1.0);
	AddStrikeToSequence(Continuing, Stopped, MitigatedHits, MissChance, Aim.bOnlyMultiHitWithSuccess && ExtraShots > 0,
		StrikeChance, Sustain, Ability, true);
	ExpectedDamage = PrimaryMean;
	if (ExtraShots > 0 && StrikeChance > 0.0)
	{
		if (!GetStrikeDamage(Ability, Target, Breakdown, Display, MitigatedHits, MissChance, true, true))
			return false;
		ExtraMean = class'DamageOutcomeLib'.static.MeanDamage(Display, "Burst follow-up");
		for (ShotIndex = 0; ShotIndex < ExtraShots && StrikeChance > 0.0; ++ShotIndex)
		{
			ExpectedDamage += StrikeChance * ExtraMean;
			AddStrikeToSequence(Continuing, Stopped, MitigatedHits, MissChance,
				Aim.bOnlyMultiHitWithSuccess && ShotIndex + 1 < ExtraShots, StrikeChance, Sustain, Ability, true, true);
		}
	}
	Lethal = GetSequenceLethalChance(Continuing, Stopped, Sustain, string(Ability.GetMyTemplateName()) $ " full burst");
	KillChance = class'PercentageLib'.static.RoundPercentage(100.0 * Lethal);
	`DEBUG("BURST_TOTAL" @ Ability.GetMyTemplateName() @ "Shots=" @ (1 + ExtraShots) @ "OpenerMean=" @ PrimaryMean
		@ "FollowUpMean=" @ ExtraMean @ "ExpectedDamage=" @ ExpectedDamage @ "KillChance%=" @ (100.0 * Lethal));
	return true;
}

/** Combines a strike's damage with the preceding strikes and records any branch that ends on a miss. */
private static function AddStrikeToSequence(out array<DamageBreakdownOutcome> Continuing, out array<DamageBreakdownOutcome> Stopped,
	array<DamageBreakdownOutcome> MitigatedHits, float MissChance, bool bNextRequiresHit, out float StrikeChance,
	out SequenceSustain Sustain, XComGameState_Ability Strike, optional bool bSameActivation, optional bool bAdditionalTarget)
{
	local DamageBreakdownOutcome Outcome;

	if (bNextRequiresHit)
	{
		// A miss ends the chain and preserves the damage from earlier strikes.
		foreach Continuing(Outcome)
			class'DamageOutcomeLib'.static.AddOutcome(Stopped, Outcome.Damage.Min, Outcome.Chance * MissChance, , Outcome.bInstantKill);
		StrikeChance *= 1.0 - MissChance;
	}
	else
		class'DamageOutcomeLib'.static.AddOutcome(MitigatedHits, 0, MissChance);

	if (MitigatedHits.Length == 0)
		Continuing.Length = 0;
	else if (Continuing.Length > 0)
		class'DamageOutcomeLib'.static.AddIndependentOutcomes(Continuing, MitigatedHits);

	if (Sustain.Rules.TriggerChance > 0)
		ResolveStrikeSustain(Continuing, MitigatedHits, Sustain, class'KillChanceLib'.static.BypassesSustain(Strike, bAdditionalTarget),
			bSameActivation, bNextRequiresHit ? MissChance : 0.0);
}

/** Resolves Sustain when damage first reaches lethal, before another strike can add overkill. */
private static function ResolveStrikeSustain(out array<DamageBreakdownOutcome> Continuing,
	const out array<DamageBreakdownOutcome> StrikeRolls, out SequenceSustain Sustain, bool bBypassesSustain,
	bool bSameActivation, float StoppingMissChance)
{
	local DamageBreakdownOutcome Outcome;
	local float ProcChance, PendingWeight, ZeroDamageWeight;
	local int RollIndex;

	if (Sustain.PendingStasisWeight > 0.0)
	{
		Sustain.ProtectedWeight += Sustain.PendingStasisWeight * StoppingMissChance;
		foreach StrikeRolls(Outcome)
		{
			if (Outcome.bInstantKill || Outcome.Damage.Min >= 1)
				Sustain.KillWeight += Sustain.PendingStasisWeight * Outcome.Chance;
			else
				ZeroDamageWeight += Outcome.Chance;
		}
		Sustain.PendingStasisWeight *= ZeroDamageWeight;
	}

	for (RollIndex = Continuing.Length - 1; RollIndex >= 0; --RollIndex)
	{
		Outcome = Continuing[RollIndex];
		if (!Outcome.bInstantKill && Outcome.Damage.Min < Sustain.Rules.TargetHP)
			continue;
		ProcChance = (Outcome.bInstantKill || bBypassesSustain) ? 0.0 : class'KillChanceLib'.static.ChanceToSustain(Sustain.Rules, Outcome.Damage.Min);
		PendingWeight += Outcome.Chance * ProcChance;
		Sustain.KillWeight += Outcome.Chance * (1.0 - ProcChance);
		Continuing.Remove(RollIndex, 1);
		`DEBUG("SUSTAIN_SEQUENCE_ROLL" @ "Damage=" @ Outcome.Damage.Min @ "RollWeight=" @ Outcome.Chance @ "SustainChance=" @ ProcChance);
	}
	// Burst strikes resolve in one game state. The target stays at 1 HP until the stasis event is processed.
	if (bSameActivation)
		Sustain.PendingStasisWeight += PendingWeight;
	else
		Sustain.ProtectedWeight += PendingWeight;
}

/** Returns the probability that the sequence kills the selected target. */
private static function float GetSequenceLethalChance(const out array<DamageBreakdownOutcome> Continuing,
	array<DamageBreakdownOutcome> Total, const out SequenceSustain Sustain, string Label)
{
	local DamageBreakdownOutcome Outcome;
	local float Weight;

	if (Sustain.Rules.TriggerChance > 0)
	{
		Weight = Sustain.KillWeight + Sustain.PendingStasisWeight + Sustain.ProtectedWeight;
		foreach Total(Outcome)
			Weight += Outcome.Chance;
		foreach Continuing(Outcome)
			Weight += Outcome.Chance;
		return Weight > 0.0 ? Sustain.KillWeight / Weight : 0.0;
	}
	foreach Continuing(Outcome)
		class'DamageOutcomeLib'.static.AddOutcome(Total, Outcome.Damage.Min, Outcome.Chance, , Outcome.bInstantKill);
	return class'DamageOutcomeLib'.static.ChanceToReachDamage(Total, Sustain.Rules.TargetHP, Label);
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
	local array<DamageBreakdownOutcome> Display, MitigatedHits, Continuing, Stopped;
	local SequenceSustain Sustain;
	local int StrikeIndex;
	local bool bNextRequiresHit;
	local float StrikeMean, Expected, MissChance, StrikeChance, Contribution;

	if (TryGetAmmoSequenceMetrics(First, Shooter, Target, FirstBreakdown, ExpectedDamage, KillChance))
		return true;
	if (First.GetMyTemplate().AdditionalAbilities.Length == 0 || First.GetMyTemplate().PostActivationEvents.Length == 0
		|| Target.PrimaryTarget.ObjectID == 0 || !FindStrikes(First, Shooter, Strikes))
		return false;
	Victim = XComGameState_Unit(`XCOMHISTORY.GetGameStateForObjectID(Target.PrimaryTarget.ObjectID));
	if (Victim == none || !Victim.IsAlive())
		return false;

	// Both supported listeners forward the opener's primary target when their
	// event fires. The follow-up can be absent from the pre-shot action cache.
	FollowUpTarget.PrimaryTarget = Target.PrimaryTarget;
	Sustain.Rules = class'KillChanceLib'.static.GetSustainPreview(Victim);
	StrikeChance = 1.0;
	class'DamageOutcomeLib'.static.AddOutcome(Continuing, 0, 1.0);
	for (StrikeIndex = 0; StrikeIndex < Strikes.Length && StrikeChance > 0.0; ++StrikeIndex)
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

		AddStrikeToSequence(Continuing, Stopped, MitigatedHits, MissChance, bNextRequiresHit, StrikeChance, Sustain, Strike);
	}

	ExpectedDamage = Expected;
	KillChance = class'PercentageLib'.static.RoundPercentage(100.0 *
		GetSequenceLethalChance(Continuing, Stopped, Sustain, string(First.GetMyTemplateName()) $ " full sequence"));
	return true;
}
