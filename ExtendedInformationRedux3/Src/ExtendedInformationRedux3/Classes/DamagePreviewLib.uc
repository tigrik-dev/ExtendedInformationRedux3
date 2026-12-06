/**
 * DamagePreviewLib
 *
 * Core utility responsible for generating detailed damage previews
 * for abilities in XCOM 2.
 *
 * Responsibilities:
 * - Aggregate damage from multiple sources (weapon, ammo, effects, upgrades)
 * - Separate normal and crit damage breakdowns
 * - Support both template-based and fallback preview systems
 * - Provide detailed per-source damage contributions
 * - Build weighted normal, critical, and graze outcomes for shot metrics
 * - Supply separate display and armor-mitigated outcome distributions
 *
 * @author Mr.Nice
 */
class DamagePreviewLib extends Object dependson(EI_DamagePreviewHelperAPI) implements(EI_DamagePreviewHelperAPI);

`include(ExtendedInformationRedux3\Src\ExtendedInformationRedux3\EIR_LoggerMacros.uci)
`include(ExtendedInformationRedux3\Src\ModConfigMenuAPI\MCM_API_CfgHelpers.uci)

// Computes minimum damage from WeaponDamageValue
`define MINDAM(WEPDAM) ( `WEPDAM.Damage - `WEPDAM.Spread )

// Computes maximum damage from WeaponDamageValue
`define MAXDAM(WEPDAM) ( `WEPDAM.Damage + `WEPDAM.Spread + int(bool(`WEPDAM.PlusOne)) )

// Resolves label string from damage modifier
`define LABELFROMMOD(MOD) class'Helpers'.static.GetMessageFromDamageModifierInfo(`MOD)

// Adds damage item into breakdown (merge or insert)
`define ADDDAMITEM(TYPE, NOTBONUS) if (DamageItem.Min!=0 || DamageItem.Max!=0) \\
	{														\\		
		i=`{TYPE}Damage.InfoList.Find('Label', DamageItem.Label); \\
		if (i!=INDEX_NONE && DamageItem.Label!="")			\\
		{													\\
			`{TYPE}Damage.InfoList[i].Min+=DamageItem.Min;	\\
			`{TYPE}Damage.InfoList[i].Max+=DamageItem.Max;	\\
			if (`{TYPE}Damage.InfoList[i].Min==0 && `{TYPE}Damage.InfoList[i].Max==0) \\
			{												\\
				`{TYPE}Damage.InfoList.Remove(i, 1);		\\
				`if (`NOTBONUS) `else `{TYPE}Damage.Bonus--; `endif \\
			}												\\
		}													\\
		else												\\
		{													\\
			`{TYPE}Damage.InfoList.AddItem(DamageItem);		\\
			`if (`NOTBONUS) `else `{TYPE}Damage.Bonus++; `endif \\
		}													\\
		`{TYPE}Damage.Min+=DamageItem.Min;					\\
		`{TYPE}Damage.Max+=DamageItem.Max;					\\
	}														\\

// Inserts damage item at beginning
`define INSERTDAMITEM(TYPE, NOTBONUS) `INSERTDAMITEM_TOINDEX(`TYPE, 0, `NOTBONUS)

// Insert damage item at index (if no existing item with same label, else update that one)
`define INSERTDAMITEM_TOINDEX(TYPE, INDEX, NOTBONUS) if (DamageItem.Min!=0 || DamageItem.Max!=0) \\
	{														\\		
		i=`{TYPE}Damage.InfoList.Find('Label', DamageItem.Label); \\
		if (i!=INDEX_NONE && DamageItem.Label!="")			\\
		{													\\
			`{TYPE}Damage.InfoList[i].Min+=DamageItem.Min;	\\
			`{TYPE}Damage.InfoList[i].Max+=DamageItem.Max;	\\
			if (`{TYPE}Damage.InfoList[i].Min==0 && `{TYPE}Damage.InfoList[i].Max==0) \\
			{												\\
				`{TYPE}Damage.InfoList.Remove(i, 1);		\\
				`if (`NOTBONUS) `else `{TYPE}Damage.Bonus--; `endif \\
			}												\\
		}													\\
		else												\\
		{													\\
			`{TYPE}Damage.InfoList.InsertItem(min(`INDEX, `{TYPE}Damage.InfoList.Length), DamageItem);	\\
			`if (`NOTBONUS) `else `{TYPE}Damage.Bonus++; `endif \\
		}													\\
		`{TYPE}Damage.Min+=DamageItem.Min;					\\
		`{TYPE}Damage.Max+=DamageItem.Max;					\\
	}														\\

// Adds weapon damage to both Normal and Crit
`define ADDTOBOTH(WEPDAM) DamageItem.Min=`MINDAM(`WEPDAM);	\\
	DamageItem.Max=`MAXDAM(`WEPDAM);		\\
	`ADDDAMITEM(Normal, true);					\\
	DamageItem.Min=`WEPDAM.Crit;			\\
	DamageItem.Max=`WEPDAM.Crit;			\\
	`ADDDAMITEM(Crit, true)						\\

// Inserts weapon damage to both Normal and Crit
`define INSERTTOBOTH(WEPDAM) DamageItem.Min=`MINDAM(`WEPDAM);	\\
	DamageItem.Max=`MAXDAM(`WEPDAM);		\\
	OriginalPierce+=`WEPDAM.Pierce;         \\
	OriginalShred+=`WEPDAM.Shred;           \\
	`INSERTDAMITEM(Normal, true);					\\
	DamageItem.Min=`WEPDAM.Crit;			\\
	DamageItem.Max=`WEPDAM.Crit;			\\
	`INSERTDAMITEM(Crit, true)					\\

/**
 * Builds an ability's damage preview and, when requested, its distributions.
 * Uses custom preview callbacks first. If they supply only damage ranges,
 * the outcome builder estimates probabilities from those endpoints.
 *
 * @param AbilityState   Ability being evaluated.
 * @param TargetRef   Reference to the preview target.
 * @param NormalDamage   Output normal damage range and breakdown.
 * @param CritDamage   Output bonus critical damage range and breakdown.
 * @param NormalMitigationDamage   Output normal damage breakdown after armor mitigation.
 * @param CritMitigationDamage   Output bonus critical damage breakdown after armor mitigation.
 * @param DisplayOutcomes   Shot outcomes using the armor display setting.
 * @param MitigatedOutcomes   Shot outcomes with applicable armor mitigation, regardless of the display setting.
 * @param bBuildOutcomes   Whether to build probability distributions as well as ranges.
 */
static function GetDamagePreview(XComGameState_Ability AbilityState, StateObjectReference TargetRef, optional out DamageBreakdown NormalDamage, optional out DamageBreakdown CritDamage, optional out DamageBreakdown NormalMitigationDamage, optional out DamageBreakdown CritMitigationDamage, optional out ShotDamageOutcomes DisplayOutcomes, optional out ShotDamageOutcomes MitigatedOutcomes, optional bool bBuildOutcomes)
{
	local X2AbilityTemplate AbilityTemplate;
	local EI_DamagePreviewTemplateAPI EIPreview;
	local int AllowsShield;
	local string AbilityName;
	local ShotDamageOutcomes EmptyOutcomes;

	DisplayOutcomes = EmptyOutcomes;
	MitigatedOutcomes = EmptyOutcomes;

	`TRACE_ENTRY("TargetRef.ObjectID:" @ TargetRef.ObjectID);

	if (AbilityState == none)
	{
		`TRACE_IF("AbilityState == none");
		`TRACE_EXIT("");
		return;
	}

	AbilityName = AbilityState.GetMyFriendlyName();
	`TRACE("AbilityState.GetMyFriendlyName():" @ AbilityName $ ", NormalDamage:" @ DamageBreakdownToString(NormalDamage) $ ", CritDamage:" @ DamageBreakdownToString(CritDamage));

	AbilityTemplate = AbilityState.GetMyTemplate();
	EIPreview = EI_DamagePreviewTemplateAPI(AbilityTemplate);
	if (EIPreview!=none)
	{
		`TRACE_IF("EIPreview != none. AbilityState.GetMyFriendlyName():" @ AbilityName $ ", NormalDamage:" @ DamageBreakdownToString(NormalDamage) $ ", CritDamage:" @ DamageBreakdownToString(CritDamage));
		if (EIPreview.EIDamagePreviewFn(EI_DamagePreviewHelperAPI(class'XComEngine'.static.GetClassDefaultObject(default.class)), AbilityState, TargetRef, NormalDamage, CritDamage, AllowsShield))
		{
			if (bBuildOutcomes)
			{
				class'DamageOutcomeLib'.static.BuildRangePreview(NormalDamage.Min, NormalDamage.Max, CritDamage.Min, CritDamage.Max, DisplayOutcomes);
				MitigatedOutcomes = DisplayOutcomes;
			}
			`TRACE_EXIT("Used EIPreview. AbilityState.GetMyFriendlyName():" @ AbilityName $ ", NormalDamage:" @ DamageBreakdownToString(NormalDamage) $ ", CritDamage:" @ DamageBreakdownToString(CritDamage));
			return;
		}
	}
	if (AbilityTemplate.DamagePreviewFn != none)
	{
		`TRACE_IF("AbilityTemplate.DamagePreviewFn != none. AbilityState.GetMyFriendlyName():" @ AbilityName $ ", NormalDamage:" @ DamageBreakdownToString(NormalDamage) $ ", CritDamage:" @ DamageBreakdownToString(CritDamage));
		if (DamagePreviewFnHandler(AbilityState, AbilityTemplate, TargetRef, NormalDamage, CritDamage, AllowsShield))
		{
			if (bBuildOutcomes)
			{
				class'DamageOutcomeLib'.static.BuildRangePreview(NormalDamage.Min, NormalDamage.Max, CritDamage.Min, CritDamage.Max, DisplayOutcomes);
				MitigatedOutcomes = DisplayOutcomes;
			}
			`TRACE_EXIT("Used Template Fn. AbilityState.GetMyFriendlyName():" @ AbilityName $ ", NormalDamage:" @ DamageBreakdownToString(NormalDamage) $ ", CritDamage:" @ DamageBreakdownToString(CritDamage));
			return;
		}
	}
	NormalAbilityDamagePreviewWithOutcomes(AbilityState, TargetRef, NormalDamage, CritDamage, AllowsShield, NormalMitigationDamage, CritMitigationDamage, DisplayOutcomes, MitigatedOutcomes, bBuildOutcomes);
	`DEBUG("AbilityState.GetMyFriendlyName():" @ AbilityName $ ", NormalDamage:" @ DamageBreakdownToString(NormalDamage) $ ", CritDamage:" @ DamageBreakdownToString(CritDamage));
	`TRACE_EXIT("AbilityState.GetMyFriendlyName():" @ AbilityName $ ", NormalDamage:" @ DamageBreakdownToString(NormalDamage) $ ", CritDamage:" @ DamageBreakdownToString(CritDamage));
}

/**
 * Handles template-based damage preview function.
 */
static function bool DamagePreviewFnHandler(XComGameState_Ability AbilityState, X2AbilityTemplate AbilityTemplate, StateObjectReference TargetRef, out DamageBreakdown NormalDamage, out DamageBreakdown CritDamage, out int AllowsShield)
{
	local WeaponDamageValue	MinDamagePreview, MaxDamagePreview;
	local int i;
	local bool ReturnVal;
	local DamageModifierInfo DamageModInfo;
	local DamageInfo DamageItem, BalanceItem;
	local string AbilityName;

	`TRACE_ENTRY("TargetRef.ObjectID:" @ TargetRef.ObjectID );
	AbilityName = AbilityState.GetMyFriendlyName();
	`TRACE("Before AbilityTemplate.DamagePreviewFn. AbilityState.GetMyFriendlyName():" @ AbilityName $ ", NormalDamage:" @ DamageBreakdownToString(NormalDamage) $ ", CritDamage:" @ DamageBreakdownToString(CritDamage));

	ReturnVal = AbilityTemplate.DamagePreviewFn(AbilityState, TargetRef, MinDamagePreview, MaxDamagePreview, AllowsShield);

	`TRACE("After AbilityTemplate.DamagePreviewFn. ReturnVal:" @ ReturnVal $ ", AbilityState.GetMyFriendlyName():" @ AbilityName $ ", NormalDamage:" @ DamageBreakdownToString(NormalDamage) $ ", CritDamage:" @ DamageBreakdownToString(CritDamage));

	BalanceItem.Label = AbilityName;
	BalanceItem.Min = MinDamagePreview.Damage;
	BalanceItem.Max = MaxDamagePreview.Damage;

	`TRACE("AbilityState.GetMyFriendlyName():" @ AbilityName $ ", BalanceItem:" @ DamageInfoToString(BalanceItem));

	foreach MinDamagePreview.BonusDamageInfo(DamageModInfo)
	{
		DamageItem.Min = DamageModInfo.Value;
		BalanceItem.Min -= DamageItem.Min;
		DamageItem.Label = `LABELFROMMOD(DamageModInfo);
		`ADDDAMITEM(Normal);
		`TRACE("Added Damage Item. AbilityState.GetMyFriendlyName():" @ AbilityName $ ", BalanceItem:" @ DamageInfoToString(BalanceItem));
	}

	DamageItem.Min=0;
	foreach MaxDamagePreview.BonusDamageInfo(DamageModInfo)
	{
		DamageItem.Max=DamageModInfo.Value;
		BalanceItem.Max-=DamageItem.Max;
		DamageItem.Label=`LABELFROMMOD(DamageModInfo);
		`ADDDAMITEM(Normal);
		`TRACE("Added Damage Item. AbilityState.GetMyFriendlyName():" @ AbilityName $ ", BalanceItem:" @ DamageInfoToString(BalanceItem));
	}

	DamageItem=BalanceItem;
	`INSERTDAMITEM(Normal, true);
	
	DamageItem.Min = MinDamagePreview.Crit;
	DamageItem.Max = MaxDamagePreview.Crit;
	`ADDDAMITEM(Crit, true);
	
	`TRACE_EXIT("ReturnVal:" @ ReturnVal $ ", AbilityState.GetMyFriendlyName():" @ AbilityName $ ", NormalDamage:" @ DamageBreakdownToString(NormalDamage) $ ", CritDamage:" @ DamageBreakdownToString(CritDamage));
	return ReturnVal;
}

/**
 * Implements the damage preview interface for ability templates.
 * Returns the normal and critical outcome lists from the display distribution.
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
function NormalAbilityDamagePreview(XComGameState_Ability AbilityState, StateObjectReference TargetRef, out DamageBreakdown NormalDamage, out DamageBreakdown CritDamage, out int AllowsShield, optional out DamageBreakdown NormalMitigationDamage, optional out DamageBreakdown CritMitigationDamage, optional out array<DamageBreakdownOutcome> NormalDamageOutcomes, optional out array<DamageBreakdownOutcome> CritDamageOutcomes)
{
	local ShotDamageOutcomes DisplayOutcomes, MitigatedOutcomes;

	NormalAbilityDamagePreviewWithOutcomes(AbilityState, TargetRef, NormalDamage, CritDamage, AllowsShield, NormalMitigationDamage, CritMitigationDamage, DisplayOutcomes, MitigatedOutcomes, true);
	NormalDamageOutcomes = DisplayOutcomes.Normal;
	CritDamageOutcomes = DisplayOutcomes.Crit;
}

/**
 * Aggregates the ability's damage effects for the selected target.
 * When requested, combines outcomes from multiple effects or burst shots
 * within each hit type.
 *
 * @param AbilityState   Ability being evaluated.
 * @param TargetRef   Reference to the preview target.
 * @param NormalDamage   Output normal damage range and breakdown.
 * @param CritDamage   Output bonus critical damage range and breakdown.
 * @param AllowsShield   Output allowance for damage that can be applied to shields.
 * @param NormalMitigationDamage   Output normal damage breakdown after armor mitigation.
 * @param CritMitigationDamage   Output bonus critical damage breakdown after armor mitigation.
 * @param DisplayOutcomes   Shot outcomes using the armor display setting.
 * @param MitigatedOutcomes   Shot outcomes with applicable armor mitigation, regardless of the display setting.
 * @param bBuildOutcomes   Whether to build probability distributions as well as ranges.
 * @param bSingleStrike    Whether to skip adding the other shots in a burst.
 * @param bAdditionalTarget Whether to use the ability's multi-target effects on TargetRef.
 */
static function NormalAbilityDamagePreviewWithOutcomes(XComGameState_Ability AbilityState, StateObjectReference TargetRef, out DamageBreakdown NormalDamage, out DamageBreakdown CritDamage, out int AllowsShield, out DamageBreakdown NormalMitigationDamage, out DamageBreakdown CritMitigationDamage, out ShotDamageOutcomes DisplayOutcomes, out ShotDamageOutcomes MitigatedOutcomes, bool bBuildOutcomes, optional bool bSingleStrike, optional bool bAdditionalTarget, optional XComGameState_Unit PreviewAttacker, optional X2Effect_Persistent PreviewAttackerEffect, optional int PreviewHitChance)
{
	local X2AbilityTemplate AbilityTemplate;
	local X2AbilityMultiTarget_BurstFire BurstFire;
	local WeaponDamageValue	MinDamagePreview, MaxDamagePreview, EmptyDamagePreview;
	local array<X2Effect> TargetEffects;
	local XComGameState_BaseObject TargetObj;
	local Damageable DamageableTarget;
	local int i, Rupture;
	local bool bAsPrimaryTarget;
	local AvailableTarget PreviewTarget;
	local ShotBreakdown PreviewBreakdown;
	local int CalculatedHitChance;
	local DamageModifierInfo DamageModInfo;
	local X2Effect Effect;
	local DamageInfo DamageItem, BalanceItem;
	local string AbilityName;
	local ShotDamageOutcomes EffectOutcomes, SingleShotDisplay, SingleShotMitigated;
	local int ExtraShot;
	local X2Effect_ApplyWeaponDamage ApplyWeaponDamageEffect;

	`TRACE_ENTRY("TargetRef.ObjectID:" @ TargetRef.ObjectID );

	if (AbilityState==none)
	{
		`TRACE_IF("AbilityState == none");
		`TRACE_EXIT("");
		return;
	}
	AbilityName = AbilityState.GetMyFriendlyName();
	`TRACE("AbilityState.GetMyFriendlyName():" @ AbilityName $ ", NormalDamage:" @ DamageBreakdownToString(NormalDamage) $ ", CritDamage:" @ DamageBreakdownToString(CritDamage));

	AbilityTemplate = AbilityState.GetMyTemplate();
	BalanceItem.Label = AbilityName;

	if (TargetRef.ObjectID > 0)
	{
		`TRACE_IF("TargetRef.ObjectID > 0");
		if (bAdditionalTarget)
			TargetEffects = AbilityTemplate.AbilityMultiTargetEffects;
		else
			TargetEffects = AbilityTemplate.AbilityTargetEffects;
		TargetObj = `XCOMHISTORY.GetGameStateForObjectID(TargetRef.ObjectID);
		if (TargetObj != none)
		{
			`TRACE_IF("TargetObj != none");
			//DestructibleState = XComGameState_Destructible(TargetObj);
			DamageableTarget = Damageable(TargetObj);
			if (DamageableTarget != none)
			{
				`TRACE_IF("DamageableTarget != none");
				Rupture = DamageableTarget.GetRupturedValue();
			}
		}
		bAsPrimaryTarget = !bAdditionalTarget;
		if (PreviewAttacker != none)
			CalculatedHitChance = PreviewHitChance;
		else if (XComGameState_Unit(TargetObj) != none && X2AbilityToHitCalc_StandardAim(AbilityTemplate.AbilityToHitCalc) != none)
		{
			PreviewTarget.PrimaryTarget = TargetRef;
			CalculatedHitChance = AbilityState.GetShotBreakdown(PreviewTarget, PreviewBreakdown);
			`TRACE("Damage preview calculated hit chance:" @ CalculatedHitChance @ "Ability:" @ AbilityName);
		}
	}
	else if (AbilityTemplate.bUseLaunchedGrenadeEffects)
	{
		`TRACE_IF("AbilityTemplate.bUseLaunchedGrenadeEffects");
		TargetEffects = X2GrenadeTemplate(AbilityState.GetSourceWeapon().GetLoadedAmmoTemplate(AbilityState)).LaunchedGrenadeEffects;
	}
	else if (AbilityTemplate.bUseThrownGrenadeEffects)
	{
		`TRACE_IF("AbilityTemplate.bUseThrownGrenadeEffects");
		TargetEffects = X2GrenadeTemplate(ABilityState.GetSourceWeapon().GetMyTemplate()).ThrownGrenadeEffects;
	}
	else
	{
		TargetEffects = AbilityTemplate.AbilityMultiTargetEffects;
	}

	foreach TargetEffects(Effect)
	{
		if (Effect == none)
			continue;

		ApplyWeaponDamageEffect = X2Effect_ApplyWeaponDamage(Effect);
		if (ApplyWeaponDamageEffect == none || !ApplyWeaponDamageEffect.bApplyOnHit)
		{
			`TRACE_IF("!X2Effect_ApplyWeaponDamage(Effect).bApplyOnHit");
			MinDamagePreview=EmptyDamagePreview;
			MaxDamagePreview=EmptyDamagePreview;
			Effect.GetDamagePreview(TargetRef, AbilityState, bAsPrimaryTarget, MinDamagePreview , MaxDamagePreview, AllowsShield);

			BalanceItem.Min=MinDamagePreview.Damage;
			BalanceItem.Max=MaxDamagePreview.Damage;

			DamageItem.Max=0;
			foreach MinDamagePreview.BonusDamageInfo(DamageModInfo)
			{
				DamageItem.Min = DamageModInfo.Value;
				BalanceItem.Min -= DamageItem.Min;
				DamageItem.Label = `LABELFROMMOD(DamageModInfo);
				`ADDDAMITEM(Normal);
				`TRACE("Added Damage Item. AbilityState.GetMyFriendlyName():" @ AbilityName $ ", BalanceItem:" @ DamageInfoToString(BalanceItem));
			}

			DamageItem.Min=0;
			foreach MaxDamagePreview.BonusDamageInfo(DamageModInfo)
			{
				DamageItem.Max=DamageModInfo.Value;
				BalanceItem.Max-=DamageItem.Max;
				DamageItem.Label=`LABELFROMMOD(DamageModInfo);
				`ADDDAMITEM(Normal);
				`TRACE("Added Damage Item. AbilityState.GetMyFriendlyName():" @ AbilityName $ ", BalanceItem:" @ DamageInfoToString(BalanceItem));
			}

			DamageItem=BalanceItem;
			`ADDDAMITEM(Normal, true);

			DamageItem.Min = MinDamagePreview.Crit;
			DamageItem.Max = MaxDamagePreview.Crit;
			`ADDDAMITEM(Crit, true);
			if (bBuildOutcomes && (MinDamagePreview.Damage != 0 || MaxDamagePreview.Damage != 0 || DamageItem.Min != 0 || DamageItem.Max != 0))
			{
				// Generic effects expose only their final endpoints.
				class'DamageOutcomeLib'.static.BuildRangePreview(MinDamagePreview.Damage, MaxDamagePreview.Damage, DamageItem.Min, DamageItem.Max, EffectOutcomes);
				class'DamageOutcomeLib'.static.AddShotOutcomes(DisplayOutcomes, EffectOutcomes);
				class'DamageOutcomeLib'.static.AddShotOutcomes(MitigatedOutcomes, EffectOutcomes);
			}
		}
		else
		{
			GetWeaponDamagePreview(ApplyWeaponDamageEffect, TargetRef, AbilityState, bAsPrimaryTarget, NormalDamage, CritDamage, AllowsShield, NormalMitigationDamage, CritMitigationDamage, DisplayOutcomes, MitigatedOutcomes, bBuildOutcomes, Rupture, CalculatedHitChance, PreviewAttacker, PreviewAttackerEffect);
		}
	}

	`TRACE("After foreach TargetEffects(Effect). AbilityState.GetMyFriendlyName():" @ AbilityName $ ", NormalDamage:" @ DamageBreakdownToString(NormalDamage) $ ", CritDamage:" @ DamageBreakdownToString(CritDamage));

	if (!bSingleStrike && AbilityTemplate.AbilityMultiTargetStyle != none)
	{
		`TRACE_IF("AbilityTemplate.AbilityMultiTargetStyle != none");
		BurstFire = X2AbilityMultiTarget_BurstFire(AbilityTemplate.AbilityMultiTargetStyle);
		if (BurstFire != none)
		{
			`TRACE_IF("BurstFire != none");
			NormalDamage.Min += NormalDamage.Min * BurstFire.NumExtraShots;
			NormalDamage.Max += NormalDamage.Max * BurstFire.NumExtraShots;
			CritDamage.Min += CritDamage.Min * BurstFire.NumExtraShots;
			CritDamage.Max += CritDamage.Max * BurstFire.NumExtraShots;
			if (bBuildOutcomes)
			{
				SingleShotDisplay = DisplayOutcomes;
				SingleShotMitigated = MitigatedOutcomes;
				for (ExtraShot = 0; ExtraShot < BurstFire.NumExtraShots; ++ExtraShot)
				{
					class'DamageOutcomeLib'.static.AddShotOutcomes(DisplayOutcomes, SingleShotDisplay);
					class'DamageOutcomeLib'.static.AddShotOutcomes(MitigatedOutcomes, SingleShotMitigated);
				}
			}
			`TRACE("Adjusted damage based on BurstFire. AbilityState.GetMyFriendlyName():" @ AbilityName $ ", DamageItem:" @ DamageInfoToString(DamageItem));
		}
	}
	if (Rupture > 0 && (NormalDamage.Min > 0 || NormalDamage.Max > 0))
	{
		`TRACE_IF("Rupture > 0 && (NormalDamage.Min > 0 || NormalDamage.Max > 0)");
		DamageItem.Min = NormalDamage.Min > 0 ? Rupture : 0;
		DamageItem.Max = NormalDamage.Max > 0 ? Rupture : 0;
		DamageItem.Label = class'X2StatusEffects'.default.RupturedFriendlyName;
		`ADDDAMITEM(Normal);
		`TRACE("Added Damage Item. AbilityState.GetMyFriendlyName():" @ AbilityName $ ", DamageItem:" @ DamageInfoToString(DamageItem));
	}
	`TRACE_EXIT("AbilityState.GetMyFriendlyName():" @ AbilityName $ ", NormalDamage:" @ DamageBreakdownToString(NormalDamage) $ ", CritDamage:" @ DamageBreakdownToString(CritDamage));
}

/**
 * Adds a weapon damage effect to the preview.
 * Builds the tooltip ranges and optionally runs each discrete weapon roll
 * through the damage modifiers and armor calculation.
 *
 * @param WepDamEffect   Weapon damage effect associated with the ability.
 * @param TargetRef   Reference to the preview target.
 * @param AbilityState   Ability being evaluated.
 * @param bAsPrimaryTarget   Whether to set the preview context's primary target to TargetRef.
 * @param NormalDamage   Output normal damage range and breakdown.
 * @param CritDamage   Output bonus critical damage range and breakdown.
 * @param AllowsShield   Output allowance for damage that can be applied to shields.
 * @param NormalMitigationDamage   Output normal damage breakdown after armor mitigation.
 * @param CritMitigationDamage   Output bonus critical damage breakdown after armor mitigation.
 * @param DisplayOutcomes   Shot outcomes using the armor display setting.
 * @param MitigatedOutcomes   Shot outcomes with applicable armor mitigation, regardless of the display setting.
 * @param bBuildOutcomes   Whether to build probability distributions as well as ranges.
 * @param Rupture   Existing rupture damage bonus on the target.
 * @param CalculatedHitChance   Hit chance to supply to damage modifier hooks.
 */
static function GetWeaponDamagePreview(X2Effect_ApplyWeaponDamage WepDamEffect, StateObjectReference TargetRef, XComGameState_Ability AbilityState, bool bAsPrimaryTarget, out DamageBreakdown NormalDamage, out DamageBreakdown CritDamage, out int AllowsShield, out DamageBreakdown NormalMitigationDamage, out DamageBreakdown CritMitigationDamage, out ShotDamageOutcomes DisplayOutcomes, out ShotDamageOutcomes MitigatedOutcomes, bool bBuildOutcomes, int Rupture, optional int CalculatedHitChance, optional XComGameState_Unit PreviewAttacker, optional X2Effect_Persistent PreviewAttackerEffect)
{
	local XComGameStateHistory History;
	local XComGameState_Unit TargetUnit, SourceUnit;
	local XComGameState_Item SourceWeapon, LoadedAmmo;
	local WeaponDamageValue BaseDamageValue, ExtraDamageValue, AmmoDamageValue, BonusEffectDamageValue, UpgradeDamageValue;
	local X2Condition ConditionIter;
	local name AvailableCode;
	local X2AmmoTemplate AmmoTemplate;
	local StateObjectReference EffectRef;
	local XComGameState_Effect EffectState;
	local X2Effect_Persistent EffectTemplate;
	local int i;
	local EffectAppliedData TestEffectParams;
	local name DamageType;
	local array<X2WeaponUpgradeTemplate> WeaponUpgradeTemplates;
	local X2WeaponUpgradeTemplate WeaponUpgradeTemplate;
	local array<Name> AppliedDamageTypes;
	local bool bDoesDamageIgnoreShields;

	local DamageInfo DamageItem, DamageItemCrit;
	local int RollDamage, RollSpread, RollCrit, RollPierce, RollShred;
	local array<int> PlusOneChances;
	local string AbilityName;

	// Begin CHL Issue #1540 - variables for cover DR	
	local int OriginalMitigation, OriginalPierce, OriginalShred;
	local int AppliedMandatoryMitigationMin, AppliedMandatoryMitigationMax;
	local int MinDamage, MaxDamage;
	local int UnconditionalShred;
	// End CHL Issue #1540

	local int IgnoreArmor, IgnoreShields; // CHL Issue #1542

	`TRACE_ENTRY("TargetRef.ObjectID:" @ TargetRef.ObjectID $ ", bAsPrimaryTarget:" @ bAsPrimaryTarget);

	bDoesDamageIgnoreShields = WepDamEffect.bBypassShields;

	History=`XCOMHistory;

	if (AbilityState.SourceAmmo.ObjectID > 0)
		SourceWeapon = AbilityState.GetSourceAmmo();
	else
		SourceWeapon = AbilityState.GetSourceWeapon();

	AbilityName=AbilityState.GetMyFriendlyName();

	`TRACE("AbilityState.GetMyFriendlyName():" @ AbilityName $ ", NormalDamage:" @ DamageBreakdownToString(NormalDamage) $ ", CritDamage:" @ DamageBreakdownToString(CritDamage));
	
	TargetUnit = XComGameState_Unit(History.GetGameStateForObjectID(TargetRef.ObjectID));
	SourceUnit = PreviewAttacker;
	if (SourceUnit == none)
		SourceUnit = XComGameState_Unit(History.GetGameStateForObjectID(AbilityState.OwnerStateObject.ObjectID));

	`TRACE("HasTargetUnit:" @ (TargetUnit != none) $ ", HasSourceUnit:" @ (SourceUnit != none));

	if (TargetUnit != None)
	{
		`TRACE_IF("TargetUnit != none");
		foreach WepDamEffect.TargetConditions(ConditionIter)
		{
			AvailableCode = ConditionIter.AbilityMeetsCondition(AbilityState, TargetUnit);
			if (AvailableCode != 'AA_Success')
			{
				`TRACE_EXIT("AvailableCode != 'AA_Success'");
				return;
			}
			AvailableCode = ConditionIter.MeetsCondition(TargetUnit);
			if (AvailableCode != 'AA_Success')
			{
				`TRACE_EXIT("AvailableCode != 'AA_Success'");
				return;
			}
			AvailableCode = ConditionIter.MeetsConditionWithSource(TargetUnit, SourceUnit);
			if (AvailableCode != 'AA_Success')
			{
				`TRACE_EXIT("AvailableCode != 'AA_Success'");
				return;
			}
		}
		foreach WepDamEffect.DamageTypes(DamageType)
		{
			if (TargetUnit.IsImmuneToDamage(DamageType))
			{
				`TRACE_EXIT("TargetUnit.IsImmuneToDamage(DamageType)");
				return;
			}
		}
	}

	if (WepDamEffect.bAlwaysKillsCivilians && TargetUnit != None && TargetUnit.GetTeam() == eTeam_Neutral)
	{
		`TRACE_IF("WepDamEffect.bAlwaysKillsCivilians && TargetUnit != None && TargetUnit.GetTeam() == eTeam_Neutral");
		DamageItem.Label=AbilityName;
		DamageItem.Min=TargetUnit.GetCurrentStat(eStat_HP) + TargetUnit.GetCurrentStat(eStat_ShieldHP) - NormalDamage.Min;
		DamageItem.Max=TargetUnit.GetCurrentStat(eStat_HP) + TargetUnit.GetCurrentStat(eStat_ShieldHP) - NormalDamage.Max;
		`ADDDAMITEM(Normal);
		if (bBuildOutcomes)
		{
			RollDamage = int(TargetUnit.GetCurrentStat(eStat_HP) + TargetUnit.GetCurrentStat(eStat_ShieldHP));
			class'DamageOutcomeLib'.static.BuildUniformOutcomes(RollDamage, RollDamage, DisplayOutcomes.Normal);
			DisplayOutcomes.Crit = DisplayOutcomes.Normal;
			DisplayOutcomes.Graze = DisplayOutcomes.Normal;
			MitigatedOutcomes = DisplayOutcomes;
		}
		`TRACE("Added Damage Item. AbilityState.GetMyFriendlyName():" @ AbilityName $ ", DamageItem:" @ DamageInfoToString(DamageItem));
		`TRACE_EXIT("AbilityState.GetMyFriendlyName():" @ AbilityName $ ", NormalDamage:" @ DamageBreakdownToString(NormalDamage) $ ", CritDamage:" @ DamageBreakdownToString(CritDamage));
		return;
	}

	BonusEffectDamageValue = WepDamEffect.GetBonusEffectDamageValue(AbilityState, SourceUnit, SourceWeapon, TargetRef);
	WepDamEffect.ModifyDamageValue(BonusEffectDamageValue, TargetUnit, AppliedDamageTypes);
	DamageItem.Label=AbilityName;
	`INSERTTOBOTH(BonusEffectDamageValue);
	if (bBuildOutcomes)
		AddDamageRollComponent(BonusEffectDamageValue, RollDamage, RollSpread, RollCrit, PlusOneChances);
	`TRACE("Added BonusEffectDamageValue. AbilityState.GetMyFriendlyName():" @ AbilityName $ ", NormalDamage:" @ DamageBreakdownToString(NormalDamage) $ ", CritDamage:" @ DamageBreakdownToString(CritDamage));

	if (SourceWeapon != None)
	{
		`TRACE_IF("SourceWeapon != None");
		if (WepDamEffect.bAllowWeaponUpgrade)
		{
			`TRACE_IF("WepDamEffect.bAllowWeaponUpgrade");
			WeaponUpgradeTemplates = SourceWeapon.GetMyWeaponUpgradeTemplates();
			foreach WeaponUpgradeTemplates(WeaponUpgradeTemplate)
			{
				if (WeaponUpgradeTemplate.BonusDamage.Tag == WepDamEffect.DamageTag)
				{
					`TRACE_IF("WeaponUpgradeTemplate.BonusDamage.Tag == WepDamEffect.DamageTag");
					UpgradeDamageValue = WeaponUpgradeTemplate.BonusDamage;

					WepDamEffect.ModifyDamageValue(UpgradeDamageValue, TargetUnit, AppliedDamageTypes);

					UpgradeDamageValue.PlusOne=0;
					DamageItem.Label=WeaponUpgradeTemplate.GetItemFriendlyName();
					`INSERTTOBOTH(UpgradeDamageValue);
					if (bBuildOutcomes)
					{
						if (WeaponUpgradeTemplate.GetBonusAmountFn != none)
							UpgradeDamageValue.Damage = WeaponUpgradeTemplate.GetBonusAmountFn(WeaponUpgradeTemplate);
						AddDamageRollComponent(UpgradeDamageValue, RollDamage, RollSpread, RollCrit, PlusOneChances);
					}
					`TRACE("Added UpgradeDamageValue. AbilityState.GetMyFriendlyName():" @ AbilityName $ ", NormalDamage:" @ DamageBreakdownToString(NormalDamage) $ ", CritDamage:" @ DamageBreakdownToString(CritDamage));
				}
			}
		}

		// Treat new CH upgrade damage as base damage unless a tag is specified
		if (!WepDamEffect.bAllowWeaponUpgrade)
		{
			`TRACE_IF("!WepDamEffect.bAllowWeaponUpgrade");
			WeaponUpgradeTemplates = SourceWeapon.GetMyWeaponUpgradeTemplates();
		}
		foreach WeaponUpgradeTemplates(WeaponUpgradeTemplate)
		{
			if ((!WepDamEffect.bIgnoreBaseDamage && WepDamEffect.DamageTag == '') || WeaponUpgradeTemplate.CHBonusDamage.Tag == WepDamEffect.DamageTag)
			{
				`TRACE_IF("(!WepDamEffect.bIgnoreBaseDamage && WepDamEffect.DamageTag == '') || WeaponUpgradeTemplate.CHBonusDamage.Tag == WepDamEffect.DamageTag");
				UpgradeDamageValue = WeaponUpgradeTemplate.CHBonusDamage;

				WepDamEffect.ModifyDamageValue(UpgradeDamageValue, TargetUnit, AppliedDamageTypes);

				UpgradeDamageValue.PlusOne=0;
				DamageItem.Label=WeaponUpgradeTemplate.GetItemFriendlyName();
				`INSERTTOBOTH(UpgradeDamageValue);
				if (bBuildOutcomes)
					AddDamageRollComponent(UpgradeDamageValue, RollDamage, RollSpread, RollCrit, PlusOneChances);
				`TRACE("Added UpgradeDamageValue. AbilityState.GetMyFriendlyName():" @ AbilityName $ ", NormalDamage:" @ DamageBreakdownToString(NormalDamage) $ ", CritDamage:" @ DamageBreakdownToString(CritDamage));
			}
		}

		if (SourceWeapon.HasLoadedAmmo() && !WepDamEffect.bIgnoreBaseDamage)
		{
			`TRACE_IF("SourceWeapon.HasLoadedAmmo() && !WepDamEffect.bIgnoreBaseDamage");
			LoadedAmmo = XComGameState_Item(History.GetGameStateForObjectID(SourceWeapon.LoadedAmmo.ObjectID));
			AmmoTemplate = X2AmmoTemplate(LoadedAmmo.GetMyTemplate()); 
			if (AmmoTemplate != None)
			{
				`TRACE_IF("AmmoTemplate != None");
				AmmoTemplate.GetTotalDamageModifier(LoadedAmmo, SourceUnit, TargetUnit, AmmoDamageValue);
				bDoesDamageIgnoreShields = AmmoTemplate.bBypassShields || bDoesDamageIgnoreShields;
			}
			else
			{
				`TRACE_IF("AmmoTemplate == None");
				LoadedAmmo.GetBaseWeaponDamageValue(TargetUnit, AmmoDamageValue);
			}
			WepDamEffect.ModifyDamageValue(AmmoDamageValue, TargetUnit, AppliedDamageTypes);
			DamageItem.Label=LoadedAmmo.GetMyTemplate().GetItemFriendlyName(LoadedAmmo.ObjectID);
			`INSERTTOBOTH(AmmoDamageValue);
			if (bBuildOutcomes)
				AddDamageRollComponent(AmmoDamageValue, RollDamage, RollSpread, RollCrit, PlusOneChances);
			`TRACE("Added AmmoDamageValue. AbilityState.GetMyFriendlyName():" @ AbilityName $ ", NormalDamage:" @ DamageBreakdownToString(NormalDamage) $ ", CritDamage:" @ DamageBreakdownToString(CritDamage));
		}

		if (!WepDamEffect.bIgnoreBaseDamage)
		{
			`TRACE_IF("!WepDamEffect.bIgnoreBaseDamage");
			SourceWeapon.GetBaseWeaponDamageValue(TargetUnit, BaseDamageValue);
			WepDamEffect.ModifyDamageValue(BaseDamageValue, TargetUnit, AppliedDamageTypes);
			DamageItem.Label=SourceWeapon.GetMyTemplate().GetItemFriendlyName(SourceWeapon.ObjectID);
			`INSERTTOBOTH(BaseDamageValue);
			if (bBuildOutcomes)
				AddDamageRollComponent(BaseDamageValue, RollDamage, RollSpread, RollCrit, PlusOneChances);
			`TRACE("Added BaseDamageValue. AbilityState.GetMyFriendlyName():" @ AbilityName $ ", NormalDamage:" @ DamageBreakdownToString(NormalDamage) $ ", CritDamage:" @ DamageBreakdownToString(CritDamage));
		}
		if (WepDamEffect.DamageTag != '')
		{
			`TRACE_IF("WepDamEffect.DamageTag != ''");
			SourceWeapon.GetWeaponDamageValue(TargetUnit, WepDamEffect.DamageTag, ExtraDamageValue);
			WepDamEffect.ModifyDamageValue(ExtraDamageValue, TargetUnit, AppliedDamageTypes);
			DamageItem.Label=SourceWeapon.GetMyTemplate().GetItemFriendlyName(SourceWeapon.ObjectID);
			`INSERTTOBOTH(ExtraDamageValue);
			if (bBuildOutcomes)
				AddDamageRollComponent(ExtraDamageValue, RollDamage, RollSpread, RollCrit, PlusOneChances);
			`TRACE("Added ExtraDamageValue. AbilityState.GetMyFriendlyName():" @ AbilityName $ ", NormalDamage:" @ DamageBreakdownToString(NormalDamage) $ ", CritDamage:" @ DamageBreakdownToString(CritDamage));
		}
	}

	TestEffectParams.AbilityInputContext.AbilityRef = AbilityState.GetReference();
	TestEffectParams.AbilityInputContext.AbilityTemplateName = AbilityState.GetMyTemplateName();
	TestEffectParams.ItemStateObjectRef = AbilityState.SourceWeapon;
	TestEffectParams.AbilityStateObjectRef = AbilityState.GetReference();
	if (SourceUnit != none)
	{
		TestEffectParams.SourceStateObjectRef = SourceUnit.GetReference();
		TestEffectParams.PlayerStateObjectRef = SourceUnit.ControllingPlayer;
	}
	TestEffectParams.TargetStateObjectRef = TargetRef;
	TestEffectParams.AbilityResultContext.CalculatedHitChance = CalculatedHitChance;
	if (bAsPrimaryTarget)
	{
		`TRACE_IF("bAsPrimaryTarget");
		TestEffectParams.AbilityInputContext.PrimaryTarget = TargetRef;
	}

	// Tigrik: Add missing damage modifiers. Account for CHL #923
	ApplyPreDefaultDamageModifierEffects(History, SourceUnit, TargetUnit, AbilityState, TestEffectParams, DamageItem, DamageItemCrit, NormalDamage, CritDamage, WepDamEffect);

	if (TargetUnit != none)
	{
		`TRACE_IF("TargetUnit != none");
		foreach TargetUnit.AffectedByEffects(EffectRef)
		{
			EffectState = XComGameState_Effect(History.GetGameStateForObjectID(EffectRef.ObjectID));
			EffectTemplate = EffectState.GetX2Effect();
			DamageItem.Label=EffectTemplate.GetSpecialDamageMessageName();
			DamageItemCrit.Label=DamageItem.Label;

			TestEffectParams.AbilityResultContext.HitResult = eHit_Success;
			DamageItem.Min = EffectTemplate.GetBaseDefendingDamageModifier(EffectState, SourceUnit, Damageable(TargetUnit), AbilityState, TestEffectParams, NormalDamage.Min, WepDamEffect);
			DamageItem.Max = EffectTemplate.GetBaseDefendingDamageModifier(EffectState, SourceUnit, Damageable(TargetUnit), AbilityState, TestEffectParams, NormalDamage.Max, WepDamEffect);
			
			DamageItemCrit.Min=-DamageItem.Min;
			DamageItemCrit.Max=-DamageItem.Max;
			TestEffectParams.AbilityResultContext.HitResult = eHit_Crit;
			DamageItemCrit.Min += EffectTemplate.GetBaseDefendingDamageModifier(EffectState, SourceUnit, Damageable(TargetUnit), AbilityState, TestEffectParams, NormalDamage.Min+CritDamage.Min, WepDamEffect);
			DamageItemCrit.Max += EffectTemplate.GetBaseDefendingDamageModifier(EffectState, SourceUnit, Damageable(TargetUnit), AbilityState, TestEffectParams, NormalDamage.Max+CritDamage.Max, WepDamEffect);
			`ADDDAMITEM(Normal);
			DamageItem=DamageItemCrit;
			`ADDDAMITEM(Crit);
			`TRACE("Adjusted for TargetUnit.AffectedByEffects. AbilityState.GetMyFriendlyName():" @ AbilityName $ ", NormalDamage:" @ DamageBreakdownToString(NormalDamage) $ ", CritDamage:" @ DamageBreakdownToString(CritDamage));
		}
	}

	RollPierce = OriginalPierce;
	RollShred = OriginalShred;
	foreach SourceUnit.AffectedByEffects(EffectRef)
	{
		EffectState = XComGameState_Effect(History.GetGameStateForObjectID(EffectRef.ObjectID));
		EffectTemplate = EffectState.GetX2Effect();

		DamageItem.Label=EffectTemplate.GetSpecialDamageMessageName();
		if (DamageItem.Label == "" && AbilityState.GetMyTemplateName() == 'Kubikuri' && EffectTemplate.IsA('X2Effect_Kubikuri'))
			DamageItem.Label = AbilityName;
		DamageItemCrit.Label=DamageItem.Label;

		TestEffectParams.AbilityResultContext.HitResult = eHit_Success;
		DamageItem.Min = EffectTemplate.GetAttackingDamageModifier_CH(EffectState, SourceUnit, Damageable(TargetUnit), AbilityState, TestEffectParams, NormalDamage.Min, WepDamEffect);
		DamageItem.Max = EffectTemplate.GetAttackingDamageModifier_CH(EffectState, SourceUnit, Damageable(TargetUnit), AbilityState, TestEffectParams, NormalDamage.Max, WepDamEffect);
			
		DamageItemCrit.Min=-DamageItem.Min;
		DamageItemCrit.Max=-DamageItem.Max;
		TestEffectParams.AbilityResultContext.HitResult = eHit_Crit;
		DamageItemCrit.Min += EffectTemplate.GetAttackingDamageModifier_CH(EffectState, SourceUnit, Damageable(TargetUnit), AbilityState, TestEffectParams, NormalDamage.Min+CritDamage.Min, WepDamEffect);
		DamageItemCrit.Max += EffectTemplate.GetAttackingDamageModifier_CH(EffectState, SourceUnit, Damageable(TargetUnit), AbilityState, TestEffectParams, NormalDamage.Max+CritDamage.Max, WepDamEffect);
		OriginalPierce += EffectTemplate.GetExtraArmorPiercing(EffectState, SourceUnit, Damageable(TargetUnit), AbilityState, TestEffectParams);
		OriginalShred += EffectTemplate.GetExtraShredValue(EffectState, SourceUnit, Damageable(TargetUnit), AbilityState, TestEffectParams);
		`ADDDAMITEM(Normal);
		DamageItem=DamageItemCrit;
		`ADDDAMITEM(Crit);
		`TRACE("Adjusted for SourceUnit.AffectedByEffects. AbilityState.GetMyFriendlyName():" @ AbilityName $ ", NormalDamage:" @ DamageBreakdownToString(NormalDamage) $ ", CritDamage:" @ DamageBreakdownToString(CritDamage));
	}

	UnconditionalShred = OriginalShred;
	foreach SourceUnit.AffectedByEffects(EffectRef)
	{
		EffectState = XComGameState_Effect(History.GetGameStateForObjectID(EffectRef.ObjectID));
		EffectTemplate = EffectState.GetX2Effect();
		OriginalShred += EffectTemplate.GetConditionalExtraShredValue(UnconditionalShred, EffectState, SourceUnit, Damageable(TargetUnit), AbilityState, TestEffectParams);
	}

	if (TargetUnit != none)
	{
		`TRACE_IF("TargetUnit != none");
		foreach TargetUnit.AffectedByEffects(EffectRef)
		{
			EffectState = XComGameState_Effect(History.GetGameStateForObjectID(EffectRef.ObjectID));
			EffectTemplate = EffectState.GetX2Effect();
			DamageItem.Label=EffectTemplate.GetSpecialDamageMessageName();
			DamageItemCrit.Label=DamageItem.Label;

			TestEffectParams.AbilityResultContext.HitResult = eHit_Success;

			DamageItem.Min = EffectTemplate.GetDefendingDamageModifier(EffectState, SourceUnit, Damageable(TargetUnit), AbilityState, TestEffectParams, NormalDamage.Min, WepDamEffect);
			DamageItem.Max = EffectTemplate.GetDefendingDamageModifier(EffectState, SourceUnit, Damageable(TargetUnit), AbilityState, TestEffectParams, NormalDamage.Max, WepDamEffect);
			
			DamageItemCrit.Min=-DamageItem.Min;
			DamageItemCrit.Max=-DamageItem.Max;
			TestEffectParams.AbilityResultContext.HitResult = eHit_Crit;
			DamageItemCrit.Min += EffectTemplate.GetDefendingDamageModifier(EffectState, SourceUnit, Damageable(TargetUnit), AbilityState, TestEffectParams, NormalDamage.Min+CritDamage.Min, WepDamEffect);
			DamageItemCrit.Max += EffectTemplate.GetDefendingDamageModifier(EffectState, SourceUnit, Damageable(TargetUnit), AbilityState, TestEffectParams, NormalDamage.Max+CritDamage.Max, WepDamEffect);
			`ADDDAMITEM(Normal);
			DamageItem=DamageItemCrit;
			`ADDDAMITEM(Crit);
			`TRACE("Adjusted for TargetUnit.AffectedByEffects. AbilityState.GetMyFriendlyName():" @ AbilityName $ ", NormalDamage:" @ DamageBreakdownToString(NormalDamage) $ ", CritDamage:" @ DamageBreakdownToString(CritDamage));
		}
	}

	// This builds the tooltip range. ApplyRolledDamageModifiers runs the same
	// Highlander hooks on each damage roll for Expected Damage and Kill Chance.
	ApplyPostDefaultDamageModifierEffects(History, SourceUnit, TargetUnit, AbilityState, TestEffectParams, DamageItem, DamageItemCrit, NormalDamage, CritDamage, WepDamEffect);

	// Dalo: Start CHL Issue #1542
	IgnoreArmor = WepDamEffect.bIgnoreArmor ? 1 : 0;
	IgnoreShields = bDoesDamageIgnoreShields ? 1 : 0;
	if (Function'XComGame.CHHelpers.TriggerOverrideDefenseBypass' != none)
	{
		class'CHHelpers'.static.GetCDO().TriggerOverrideDefenseBypass(AppliedDamageTypes, IgnoreArmor, IgnoreShields, TestEffectParams, WepDamEffect);
	}
	`TRACE("Invoked TriggerOverrideDefenseBypass. AbilityState.GetMyFriendlyName():" @ AbilityName $ ", Original Armor/Shield Ignores:" @ WepDamEffect.bIgnoreArmor $ "/" $ bDoesDamageIgnoreShields $ ", Overridden Ignores:" @ IgnoreArmor > 0 $ "/" $ IgnoreShields > 0);
	bDoesDamageIgnoreShields = IgnoreShields > 0;
	// End CHL Issue #1542
	
	if (!bDoesDamageIgnoreShields)
	{
		`TRACE_IF("!bDoesDamageIgnoreShields");
		AllowsShield += NormalDamage.Max;
	}

	NormalMitigationDamage = NormalDamage;
	CritMitigationDamage = CritDamage;

	// Dalo: Begin CHL Issue #1540 - preview armor DR
	if (TargetUnit != none && IgnoreArmor == 0)
		OriginalMitigation = TargetUnit.GetArmorMitigationForUnitFlag();
	if (OriginalMitigation > 0 && NormalDamage.Min > 0)
	{
		`TRACE_IF("Get_SHOW_MITIGATION() && TargetUnit != none && !bIgnoreArmor && NormalDamage.Min > 0");
		// Dalo: The original mitigation (and original minimum mitigation, i.e. 0)
		// are shared across both damage values, so can be initialized here.
		AppliedMandatoryMitigationMin = 0;
		AppliedMandatoryMitigationMax = 0;
		DamageItem.Label = class'XGLocalizedData'.default.ArmorMitigation;
		DamageItemCrit.Label = DamageItem.Label;
		DamageItem.Min = NormalDamage.Min;
		DamageItem.Max = NormalDamage.Max;
		DamageItemCrit.Min = NormalDamage.Min + CritDamage.Min;
		DamageItemCrit.Max = NormalDamage.Max + CritDamage.Max;

		MinDamage = DamageItem.Min;
		MaxDamage = DamageItem.Max;	
		`TRACE("First call to CalculateArmorMitigation. AbilityState.GetMyFriendlyName():" @ AbilityName $ ", MinDamage:" @ MinDamage $ ", MaxDamage:" @ MaxDamage);
		CalculateArmorMitigation(
			OriginalMitigation, 
			OriginalPierce,
			OriginalShred,
			AllowsShield,
			TestEffectParams, 
			WepDamEffect, 
			AppliedMandatoryMitigationMin,
			AppliedMandatoryMitigationMax,
			MinDamage,
			MaxDamage
		);
		DamageItem.Min = MinDamage;
		DamageItem.Max = MaxDamage;
		`TRACE("Completed first call to CalculateArmorMitigation. AbilityState.GetMyFriendlyName():" @ AbilityName $ ", MinDamage:" @ MinDamage $ ", MaxDamage:" @ MaxDamage);
		if(Get_SHOW_MITIGATION()) `INSERTDAMITEM_TOINDEX(Normal, 1);
		`INSERTDAMITEM_TOINDEX(NormalMitigation, 1);

		MinDamage = DamageItemCrit.Min;
		MaxDamage = DamageItemCrit.Max;
		`TRACE("Second call to CalculateArmorMitigation. AbilityState.GetMyFriendlyName():" @ AbilityName $ ", MinDamage:" @ MinDamage $ ", MaxDamage:" @ MaxDamage);
		CalculateArmorMitigation(
			OriginalMitigation,
			OriginalPierce,
			OriginalShred,
			AllowsShield,
			TestEffectParams,
			WepDamEffect,
			AppliedMandatoryMitigationMin,
			AppliedMandatoryMitigationMax,
			MinDamage,
			MaxDamage
		);
		`TRACE("Completed second call to CalculateArmorMitigation. AbilityState.GetMyFriendlyName():" @ AbilityName $ ", MinDamage:" @ MinDamage $ ", MaxDamage:" @ MaxDamage);
		// Dalo: Only factor *extra* mitigation (if any) into crit damage!
		// Theoretically, I suppose a mod could cause this to overflow.
		// I do not know how, but if they do, that's probably fair play?
		DamageItemCrit.Min = MinDamage - DamageItem.Min;
		DamageItemCrit.Max = MaxDamage - DamageItem.Max;
		DamageItem = DamageItemCrit;
		if(Get_SHOW_MITIGATION()) `INSERTDAMITEM_TOINDEX(Crit, 1);
		`INSERTDAMITEM_TOINDEX(CritMitigation, 1);
		`TRACE("Invoked AdjustArmorMitigation. AbilityState.GetMyFriendlyName():" @ AbilityName $ ", NormalDamage:" @ DamageBreakdownToString(NormalDamage) $ ", CritDamage:" @ DamageBreakdownToString(CritDamage));
	}
	// End CHL Issue #1540
	
	if (bBuildOutcomes)
	{
		AddWeaponEffectOutcomes(History, SourceUnit, TargetUnit, AbilityState, TestEffectParams, WepDamEffect,
			RollDamage, RollSpread, RollCrit, PlusOneChances, Rupture, OriginalMitigation, RollPierce, RollShred,
			!bDoesDamageIgnoreShields, DisplayOutcomes, MitigatedOutcomes, PreviewAttackerEffect);
	}

	`TRACE_EXIT("AbilityState.GetMyFriendlyName():" @ AbilityName $ ", NormalDamage:" @ DamageBreakdownToString(NormalDamage) $ ", CritDamage:" @ DamageBreakdownToString(CritDamage));
}

/**
 * Adds a damage component to the weapon roll inputs.
 * Damage, spread, and crit bonuses are summed. Positive PlusOne values
 * are kept separate because each one represents an independent roll.
 *
 * @param Value   Damage component after damage-type and immunity adjustments.
 * @param Damage   Accumulated base damage.
 * @param Spread   Accumulated spread.
 * @param Crit   Accumulated bonus critical damage.
 * @param PlusOneChances   Accumulated list of positive PlusOne percentages.
 */
static function AddDamageRollComponent(WeaponDamageValue Value, out int Damage, out int Spread, out int Crit, out array<int> PlusOneChances)
{
	Damage += Value.Damage;
	Spread += Value.Spread;
	Crit += Value.Crit;
	if (Value.PlusOne > 0)
	{
		`DEBUG("PLUSONE_COMPONENT: Damage=" @ Value.Damage @ "Spread=" @ Value.Spread @ "PlusOne=" @ Value.PlusOne);
		PlusOneChances.AddItem(Value.PlusOne);
	}
}

/**
 * Builds normal, critical, and graze outcomes for one weapon damage effect.
 * Applies modifiers and armor to each roll, merges equal damage values, and
 * adds the resulting distributions to the ability's accumulated outcomes.
 *
 * @param History   Game state history used to resolve active effects.
 * @param SourceUnit   Unit using the ability.
 * @param TargetUnit   Target unit, if available.
 * @param AbilityState   Ability being previewed.
 * @param Params   Preview effect context.
 * @param WepDamEffect   Weapon damage effect associated with the ability.
 * @param BaseDamage   Combined base damage before spread and PlusOne.
 * @param Spread   Combined spread around the base damage.
 * @param CritBonus   Damage added to each critical roll.
 * @param PlusOneChances   Independent +1 damage chances as integer percentages.
 * @param Rupture   Existing rupture damage bonus on the target.
 * @param Armor   Armor mitigation to use before accounting for pierce.
 * @param BasePierce   Signed piercing before attacker effects and stats.
 * @param bAllowsShield   Whether this effect can damage shields.
 * @param DisplayOutcomes   Shot outcomes using the armor display setting.
 * @param MitigatedOutcomes   Shot outcomes with applicable armor mitigation, regardless of the display setting.
 */
static function AddWeaponEffectOutcomes(XComGameStateHistory History, XComGameState_Unit SourceUnit, XComGameState_Unit TargetUnit,
	XComGameState_Ability AbilityState, EffectAppliedData Params, X2Effect_ApplyWeaponDamage WepDamEffect,
	int BaseDamage, int Spread, int CritBonus, const out array<int> PlusOneChances, int Rupture, int Armor, int BasePierce, int BaseShred,
	bool bAllowsShield, out ShotDamageOutcomes DisplayOutcomes, out ShotDamageOutcomes MitigatedOutcomes, optional X2Effect_Persistent PreviewAttackerEffect)
{
	local array<DamageBreakdownOutcome> Rolls;
	local ShotDamageOutcomes Unmitigated, Mitigated, KillOutcomes;
	local DamageBreakdownOutcome Roll;
	local int Damage, PostArmor, Pierce, Shred;
	local float RepeaterChance;
	local int DamageToKill;
	local bool bRepeaterBypassesSustain;

	class'DamageOutcomeLib'.static.BuildWeaponOutcomes(BaseDamage, Spread, PlusOneChances, Rolls);
	if (WepDamEffect.bAllowFreeKill && TargetUnit != none)
	{
		RepeaterChance = GetRepeaterChance(XComGameState_Item(History.GetGameStateForObjectID(Params.ItemStateObjectRef.ObjectID)));
		if (RepeaterChance > 0.0)
		{
			DamageToKill = int(TargetUnit.GetCurrentStat(eStat_HP) + TargetUnit.GetCurrentStat(eStat_ShieldHP));
			bRepeaterBypassesSustain = Function'XComGame.X2Effect_Persistent.FreeKillOnDamage_CH' != none;
			`DEBUG("REPEATER_PREVIEW" @ AbilityState.GetMyTemplateName() @ "ProcChanceOnDamage=" @ RepeaterChance
				@ "BypassesSustain=" @ bRepeaterBypassesSustain);
		}
	}
	`DEBUG("PLUSONE_INPUT: Ability=" @ AbilityState.GetMyFriendlyName() @ "BaseDamage=" @ BaseDamage @ "Spread=" @ Spread @ "PlusOneCount=" @ PlusOneChances.Length);
	foreach PlusOneChances(Pierce)
		`DEBUG("PLUSONE_CHANCE: " @ Pierce);
	`DEBUG("PLUSONE_MITIGATION_INPUT: Armor=" @ Armor @ "BasePierce=" @ BasePierce @ "NegativePierceConsumesArmor=" @ (Armor > 0 && BasePierce < 0));
	foreach Rolls(Roll)
		`DEBUG("PLUSONE_ROLL: Damage=" @ Roll.Damage.Min @ "Chance=" @ Roll.Chance);

	foreach Rolls(Roll)
	{
		Params.AbilityResultContext.HitResult = eHit_Success;
		Pierce = BasePierce;
		Shred = BaseShred;
		Damage = ApplyRolledDamageModifiers(History, SourceUnit, TargetUnit, AbilityState, Params, WepDamEffect, Roll, Roll.Damage.Min, Rupture, Pierce, Shred, PreviewAttackerEffect);
		PostArmor = MitigateDamageRoll(Damage, Armor, Pierce, Shred, bAllowsShield, Params, WepDamEffect);
		class'DamageOutcomeLib'.static.AddOutcome(Unmitigated.Normal, Damage, Roll.Chance, "Normal before armor");
		class'DamageOutcomeLib'.static.AddOutcome(Mitigated.Normal, PostArmor, Roll.Chance, "Normal after armor");
		if (RepeaterChance > 0.0)
			AddRepeaterOutcome(KillOutcomes.Normal, Roll.Chance, Damage, PostArmor, Shred, DamageToKill, RepeaterChance, bRepeaterBypassesSustain);

		Params.AbilityResultContext.HitResult = eHit_Crit;
		Pierce = BasePierce;
		Shred = BaseShred;
		Damage = ApplyRolledDamageModifiers(History, SourceUnit, TargetUnit, AbilityState, Params, WepDamEffect, Roll, Roll.Damage.Min + CritBonus, Rupture, Pierce, Shred, PreviewAttackerEffect);
		PostArmor = MitigateDamageRoll(Damage, Armor, Pierce, Shred, bAllowsShield, Params, WepDamEffect);
		class'DamageOutcomeLib'.static.AddOutcome(Unmitigated.Crit, Damage, Roll.Chance, "Crit before armor");
		class'DamageOutcomeLib'.static.AddOutcome(Mitigated.Crit, PostArmor, Roll.Chance, "Crit after armor");
		if (RepeaterChance > 0.0)
			AddRepeaterOutcome(KillOutcomes.Crit, Roll.Chance, Damage, PostArmor, Shred, DamageToKill, RepeaterChance, bRepeaterBypassesSustain);

		Params.AbilityResultContext.HitResult = eHit_Graze;
		Pierce = BasePierce;
		Shred = BaseShred;
		Damage = ApplyRolledDamageModifiers(History, SourceUnit, TargetUnit, AbilityState, Params, WepDamEffect, Roll,
			int(float(Roll.Damage.Min) * WepDamEffect.GRAZE_DMG_MULT), Rupture, Pierce, Shred, PreviewAttackerEffect);
		PostArmor = MitigateDamageRoll(Damage, Armor, Pierce, Shred, bAllowsShield, Params, WepDamEffect);
		class'DamageOutcomeLib'.static.AddOutcome(Unmitigated.Graze, Damage, Roll.Chance, "Graze before armor");
		class'DamageOutcomeLib'.static.AddOutcome(Mitigated.Graze, PostArmor, Roll.Chance, "Graze after armor");
		if (RepeaterChance > 0.0)
			AddRepeaterOutcome(KillOutcomes.Graze, Roll.Chance, Damage, PostArmor, Shred, DamageToKill, RepeaterChance, bRepeaterBypassesSustain);
	}

	if (Get_SHOW_MITIGATION())
		class'DamageOutcomeLib'.static.AddShotOutcomes(DisplayOutcomes, Mitigated);
	else
		class'DamageOutcomeLib'.static.AddShotOutcomes(DisplayOutcomes, Unmitigated);
	if (RepeaterChance > 0.0)
		class'DamageOutcomeLib'.static.AddShotOutcomes(MitigatedOutcomes, KillOutcomes);
	else
		class'DamageOutcomeLib'.static.AddShotOutcomes(MitigatedOutcomes, Mitigated);
	LogOutcomeList("PLUSONE_FINAL_NORMAL", Unmitigated.Normal);
	LogOutcomeList("PLUSONE_FINAL_CRIT", Unmitigated.Crit);
	LogOutcomeList("PLUSONE_FINAL_GRAZE", Unmitigated.Graze);
	LogOutcomeList("PLUSONE_FINAL_MITIGATED_NORMAL", Mitigated.Normal);
	LogOutcomeList("PLUSONE_FINAL_MITIGATED_CRIT", Mitigated.Crit);
	LogOutcomeList("PLUSONE_FINAL_MITIGATED_GRAZE", Mitigated.Graze);
}

/** Reads the chance of a stock Repeater proc from the weapon's installed upgrades. */
private static function float GetRepeaterChance(XComGameState_Item Weapon)
{
	local array<X2WeaponUpgradeTemplate> Upgrades;
	local X2WeaponUpgradeTemplate Upgrade;
	local int SuccessfulRolls;
	local float NoProcChance;

	if (Weapon == none)
	{
		`TRACE("REPEATER_SKIP: Damage effect has no source item");
		return 0.0;
	}
	Upgrades = Weapon.GetMyWeaponUpgradeTemplates();
	NoProcChance = 1.0;
	foreach Upgrades(Upgrade)
	{
		if (Upgrade == none || (Upgrade.DataName != 'FreeKillUpgrade_Bsc'
			&& Upgrade.DataName != 'FreeKillUpgrade_Adv' && Upgrade.DataName != 'FreeKillUpgrade_Sup'))
			continue;
		if (Upgrade.FreeKillFn == none || Upgrade.GetBonusAmountFn == none)
		{
			`TRACE("REPEATER_SKIP: Missing free-kill callback or bonus getter on" @ Upgrade.DataName);
			continue;
		}
		// Assume the stock roll rule for these templates. Bound delegate equality can reject stock upgrades.
		SuccessfulRolls = Clamp(Upgrade.GetBonusAmountFn(Upgrade) + 1, 0, 100);
		`DEBUG("REPEATER_UPGRADE" @ Weapon.GetMyTemplateName() @ Upgrade.DataName @ "ProcChance%=" @ SuccessfulRolls);
		NoProcChance *= 1.0 - SuccessfulRolls / 100.0;
	}
	return 1.0 - NoProcChance;
}

/** Splits one damaging outcome into its regular and Repeater branches. */
private static function AddRepeaterOutcome(out array<DamageBreakdownOutcome> Outcomes, float RollChance,
	int RawDamage, int MitigatedDamage, int Shred, int DamageToKill, float RepeaterChance, bool bBypassesSustain)
{
	if ((RawDamage <= 0 && Shred <= 0) || DamageToKill <= 0 || (!bBypassesSustain && MitigatedDamage >= DamageToKill))
		RepeaterChance = 0.0;

	class'DamageOutcomeLib'.static.AddOutcome(Outcomes, MitigatedDamage, RollChance * (1.0 - RepeaterChance));
	class'DamageOutcomeLib'.static.AddOutcome(Outcomes, DamageToKill, RollChance * RepeaterChance, , bBypassesSustain);
}

/**
 * Logs the damage and probability weight of each outcome at DEBUG level.
 *
 * @param Label   Label identifying the distribution in the log.
 * @param Outcomes   Damage outcomes to log.
 */
static function LogOutcomeList(string Label, const out array<DamageBreakdownOutcome> Outcomes)
{
	local DamageBreakdownOutcome Outcome;
	foreach Outcomes(Outcome)
		`DEBUG(Label @ "Damage=" @ Outcome.Damage.Min @ "Chance=" @ Outcome.Chance);
}

/**
 * Gets post-armor damage for a single roll by applying the existing armor
 * preview calculation to a range with identical endpoints.
 *
 * @param Damage   Damage before armor mitigation.
 * @param Armor   Armor mitigation before pierce.
 * @param Pierce   Signed piercing for this roll.
 * @param bAllowsShield   Whether this roll can damage shields.
 * @param Params   Preview context including the roll's hit result.
 * @param WepDamEffect   Weapon damage effect associated with the ability.
 * @return int   Damage remaining after armor mitigation.
 */
static function int MitigateDamageRoll(int Damage, int Armor, int Pierce, int Shred, bool bAllowsShield, EffectAppliedData Params, X2Effect_ApplyWeaponDamage WepDamEffect)
{
	local int NetMin, NetMax, MandatoryMin, MandatoryMax;

	if (Damage <= 0 || Armor <= 0)
	{
		`TRACE("OUTCOME_ARMOR: Skipped. HitResult=" @ Params.AbilityResultContext.HitResult @ "Damage=" @ Damage @ "Armor=" @ Armor @ "Pierce=" @ Pierce);
		return Damage;
	}

	NetMin = Damage;
	NetMax = Damage;
	CalculateArmorMitigation(Armor, Pierce, Shred, bAllowsShield ? Damage : 0, Params, WepDamEffect, MandatoryMin, MandatoryMax, NetMin, NetMax);
	// The range helper returns a signed adjustment, not the remaining damage.
	`DEBUG("PLUSONE_ARMOR_ROLL: HitResult=" @ Params.AbilityResultContext.HitResult @ "RawDamage=" @ Damage @ "Armor=" @ Armor @ "Pierce=" @ Pierce @ "AllowsShield=" @ bAllowsShield @ "NetArmorAdjustment=" @ NetMin @ "FinalDamage=" @ (Damage + NetMin));
	return Damage + NetMin;
}

/**
 * Applies rupture and applicable Highlander damage modifiers to one roll.
 * Pre-default and post-default stages truncate the net change at the end
 * of each stage. The roll keeps its probability while its damage changes.
 *
 * @param History   Game state history used to resolve active effects.
 * @param SourceUnit   Unit using the ability.
 * @param TargetUnit   Target unit, if available.
 * @param AbilityState   Ability being previewed.
 * @param Params   Preview context with this roll's hit result.
 * @param WepDamEffect   Weapon damage effect associated with the ability.
 * @param Roll   Original weapon roll and probability, used for tracing.
 * @param Damage   Starting damage after applying normal, crit, or graze scaling.
 * @param Rupture   Existing rupture damage bonus on the target.
 * @param Pierce   Piercing to update with attacker effects and armor piercing stats.
 * @return int   Modified damage before armor mitigation.
 */
static function int ApplyRolledDamageModifiers(XComGameStateHistory History, XComGameState_Unit SourceUnit, XComGameState_Unit TargetUnit,
	XComGameState_Ability AbilityState, const out EffectAppliedData Params, X2Effect_ApplyWeaponDamage WepDamEffect,
	DamageBreakdownOutcome Roll, int Damage, int Rupture, out int Pierce, out int Shred, optional X2Effect_Persistent PreviewAttackerEffect)
{
	local StateObjectReference EffectRef;
	local XComGameState_Effect EffectState;
	local X2Effect_Persistent EffectTemplate;
	local Damageable Target;
	local float CurrentDamage, FractionalModifier;
	local int BaseDefenseDelta, IntegerModifier, StageDamage, ExtraPierce, UnconditionalShred;
	local bool bTrace;

	bTrace = class'EIR_Logger'.default.bEnableTrace;
	if (bTrace)
	{
		`TRACE("OUTCOME_MODIFIER_BEGIN: Ability=" @ AbilityState.GetMyFriendlyName() @ "Target=" @ Params.TargetStateObjectRef.ObjectID
			@ "HitResult=" @ Params.AbilityResultContext.HitResult @ "WeaponRoll=" @ Roll.Damage.Min @ "Chance=" @ Roll.Chance
			@ "DamageAfterHitResult=" @ Damage @ "Rupture=" @ Rupture @ "BasePierce=" @ Pierce);
	}

	if (Damage > 0)
		Damage += Rupture;
	if (bTrace)
		`TRACE("OUTCOME_MODIFIER_STAGE: Rupture. DamageAfter=" @ Damage);
	if (SourceUnit == none)
	{
		`TRACE("OUTCOME_MODIFIER_END: No source unit. DamageBeforeArmor=" @ Damage @ "Pierce=" @ Pierce);
		return Damage;
	}

	Target = Damageable(TargetUnit);
	CurrentDamage = Damage;
	foreach SourceUnit.AffectedByEffects(EffectRef)
	{
		EffectState = XComGameState_Effect(History.GetGameStateForObjectID(EffectRef.ObjectID));
		EffectTemplate = EffectState.GetX2Effect();
		FractionalModifier = EffectTemplate.GetPreDefaultAttackingDamageModifier_CH(EffectState, SourceUnit, Target, AbilityState, Params, CurrentDamage, WepDamEffect, none);
		if (bTrace)
			TraceRollModifier("GetPreDefaultAttackingDamageModifier_CH", EffectTemplate, CurrentDamage, FractionalModifier);
		CurrentDamage += FractionalModifier;
	}
	if (TargetUnit != none)
	{
		foreach TargetUnit.AffectedByEffects(EffectRef)
		{
			EffectState = XComGameState_Effect(History.GetGameStateForObjectID(EffectRef.ObjectID));
			EffectTemplate = EffectState.GetX2Effect();
			FractionalModifier = EffectTemplate.GetPreDefaultDefendingDamageModifier_CH(EffectState, SourceUnit, TargetUnit, AbilityState, Params, CurrentDamage, WepDamEffect, none);
			if (bTrace)
				TraceRollModifier("GetPreDefaultDefendingDamageModifier_CH", EffectTemplate, CurrentDamage, FractionalModifier);
			CurrentDamage += FractionalModifier;
		}
	}
	// Highlander truncates the net change once at the end of each fractional stage.
	StageDamage = Damage + int(CurrentDamage - Damage);
	if (bTrace)
		`TRACE("OUTCOME_MODIFIER_STAGE: Pre-default. Input=" @ Damage @ "BeforeTruncation=" @ CurrentDamage @ "DamageAfter=" @ StageDamage);
	Damage = StageDamage;

	if (TargetUnit != none)
	{
		foreach TargetUnit.AffectedByEffects(EffectRef)
		{
			EffectState = XComGameState_Effect(History.GetGameStateForObjectID(EffectRef.ObjectID));
			EffectTemplate = EffectState.GetX2Effect();
			IntegerModifier = EffectTemplate.GetBaseDefendingDamageModifier(EffectState, SourceUnit, Target, AbilityState, Params, Damage, WepDamEffect);
			BaseDefenseDelta += IntegerModifier;
			if (bTrace)
				`TRACE("OUTCOME_MODIFIER: GetBaseDefendingDamageModifier. Effect=" @ EffectTemplate.EffectName @ "Input=" @ Damage @ "Delta=" @ IntegerModifier @ "AccumulatedDelta=" @ BaseDefenseDelta);
		}
		Damage += BaseDefenseDelta;
		if (bTrace)
			`TRACE("OUTCOME_MODIFIER_STAGE: Base defense. TotalDelta=" @ BaseDefenseDelta @ "DamageAfter=" @ Damage);
	}
	foreach SourceUnit.AffectedByEffects(EffectRef)
	{
		EffectState = XComGameState_Effect(History.GetGameStateForObjectID(EffectRef.ObjectID));
		EffectTemplate = EffectState.GetX2Effect();
		IntegerModifier = EffectTemplate.GetAttackingDamageModifier_CH(EffectState, SourceUnit, Target, AbilityState, Params, Damage, WepDamEffect);
		if (bTrace)
			TraceRollModifier("GetAttackingDamageModifier_CH", EffectTemplate, Damage, IntegerModifier);
		Damage += IntegerModifier;
		ExtraPierce = EffectTemplate.GetExtraArmorPiercing(EffectState, SourceUnit, Target, AbilityState, Params);
		Pierce += ExtraPierce;
		Shred += EffectTemplate.GetExtraShredValue(EffectState, SourceUnit, Target, AbilityState, Params);
		if (bTrace)
			`TRACE("OUTCOME_MODIFIER: GetExtraArmorPiercing. Effect=" @ EffectTemplate.EffectName @ "Delta=" @ ExtraPierce @ "PierceAfter=" @ Pierce);
	}
	if (PreviewAttackerEffect != none)
	{
		IntegerModifier = PreviewAttackerEffect.GetAttackingDamageModifier_CH(none, SourceUnit, Target, AbilityState, Params, Damage, WepDamEffect);
		if (bTrace)
			TraceRollModifier("GetAttackingDamageModifier_CH", PreviewAttackerEffect, Damage, IntegerModifier);
		Damage += IntegerModifier;
	}
	UnconditionalShred = Shred;
	foreach SourceUnit.AffectedByEffects(EffectRef)
	{
		EffectState = XComGameState_Effect(History.GetGameStateForObjectID(EffectRef.ObjectID));
		EffectTemplate = EffectState.GetX2Effect();
		Shred += EffectTemplate.GetConditionalExtraShredValue(UnconditionalShred, EffectState, SourceUnit, Target, AbilityState, Params);
	}
	ExtraPierce = int(SourceUnit.GetCurrentStat(eStat_ArmorPiercing));
	Pierce += ExtraPierce;
	if (bTrace)
		`TRACE("OUTCOME_MODIFIER_STAGE: Source armor piercing stat. Delta=" @ ExtraPierce @ "PierceAfter=" @ Pierce);
	if (TargetUnit != none)
	{
		foreach TargetUnit.AffectedByEffects(EffectRef)
		{
			EffectState = XComGameState_Effect(History.GetGameStateForObjectID(EffectRef.ObjectID));
			EffectTemplate = EffectState.GetX2Effect();
			IntegerModifier = EffectTemplate.GetDefendingDamageModifier(EffectState, SourceUnit, Target, AbilityState, Params, Damage, WepDamEffect);
			if (bTrace)
				TraceRollModifier("GetDefendingDamageModifier", EffectTemplate, Damage, IntegerModifier);
			Damage += IntegerModifier;
		}
	}

	CurrentDamage = Damage;
	foreach SourceUnit.AffectedByEffects(EffectRef)
	{
		EffectState = XComGameState_Effect(History.GetGameStateForObjectID(EffectRef.ObjectID));
		EffectTemplate = EffectState.GetX2Effect();
		FractionalModifier = EffectTemplate.GetPostDefaultAttackingDamageModifier_CH(EffectState, SourceUnit, Target, AbilityState, Params, CurrentDamage, WepDamEffect, none);
		if (bTrace)
			TraceRollModifier("GetPostDefaultAttackingDamageModifier_CH", EffectTemplate, CurrentDamage, FractionalModifier);
		CurrentDamage += FractionalModifier;
	}
	if (TargetUnit != none)
	{
		foreach TargetUnit.AffectedByEffects(EffectRef)
		{
			EffectState = XComGameState_Effect(History.GetGameStateForObjectID(EffectRef.ObjectID));
			EffectTemplate = EffectState.GetX2Effect();
			FractionalModifier = EffectTemplate.GetPostDefaultDefendingDamageModifier_CH(EffectState, SourceUnit, TargetUnit, AbilityState, Params, CurrentDamage, WepDamEffect, none);
			if (bTrace)
				TraceRollModifier("GetPostDefaultDefendingDamageModifier_CH", EffectTemplate, CurrentDamage, FractionalModifier);
			CurrentDamage += FractionalModifier;
		}
	}
	StageDamage = Damage + int(CurrentDamage - Damage);
	if (bTrace)
	{
		`TRACE("OUTCOME_MODIFIER_STAGE: Post-default. Input=" @ Damage @ "BeforeTruncation=" @ CurrentDamage @ "DamageAfter=" @ StageDamage);
		`TRACE("OUTCOME_MODIFIER_END: DamageBeforeArmor=" @ StageDamage @ "Pierce=" @ Pierce @ "Chance=" @ Roll.Chance);
	}
	return StageDamage;
}

/**
 * Traces the input, returned delta, and resulting damage of a modifier call.
 *
 * @param Hook   Name of the Highlander modifier callback.
 * @param EffectTemplate   Effect that supplied the modifier.
 * @param Damage   Damage passed to the callback.
 * @param Modifier   Signed damage change returned by the callback.
 */
static function TraceRollModifier(string Hook, X2Effect_Persistent EffectTemplate, float Damage, float Modifier)
{
	`TRACE("OUTCOME_MODIFIER:" @ Hook @ "Effect=" @ EffectTemplate.EffectName @ "Input=" @ Damage @ "Delta=" @ Modifier @ "DamageAfter=" @ (Damage + Modifier));
}

/**
 * Dalo: Helper function to handle CHL #1540. 
 *
 * A port of the #1540 armor preview pipeline to EIR. Results should be
 * identical to the code I wrote for the Highlander's {@code X2Effect_ApplyWeaponDamage::GetDamagePreview},
 * but this has been optimized for EIR's codebase... to some extent.
 * 
 * The function operates on only one hit context (normal or critical) in order to minimize code reuse.
 * Handling the resulting mitigation item for that context is left to the caller.
 *
 * Notes:
 * - At call time, {@code MinDamage} and {@code MaxDamage} should contain the final unmitigated damage values for its context,
 *   to more accurately calculate mitigation (e.g. if resisting a percentage of incoming damage).
 * - Upon completion, {@code MinDamage} and {@code MaxDamage} will contain the final mitigation values for its context,
 *   after piercing and minimum mitigation have been applied.
 *
 * @param OriginalMitigation			How much unmodified armor the unit had before we started calculating.
 * @param OriginalPierce				How much piercing the attack had before we started calculating.
 * @param OriginalShred					How much shred the attack had before we started calculating.
 * @param AllowsShield					How much shield damage the attack is allowed to deal, required by the CHL helper for issue #743
 * @param TestEffectParams				Effect application context, including hit result state.
 * @param WepDamEffect					Weapon damage effect context (passed to CHL callback; may be unused).
 * @param AppliedMandatoryMitigationMin	How much mandatory mitigation has been applied to minimum damage by a previous context (to prevent double-dipping).
 * @param AppliedMandatoryMitigationMax As above, but for maximum damage.
 * @param MinDamage						Minimum damage inflicted by the attack in this context.
 * @param MaxDamage						Maximum damage inflicted by the attack in this context.
 */
static function CalculateArmorMitigation(
	int OriginalMitigation, 
	int OriginalPierce,
	int OriginalShred,
	int AllowsShield,
	EffectAppliedData TestEffectParams, 
	X2Effect_ApplyWeaponDamage WepDamEffect,
	out int AppliedMandatoryMitigationMin, 
	out int AppliedMandatoryMitigationMax,
	out int MinDamage,
	out int MaxDamage
) { 
	// My CH helper expects mitigation data to come in a WDV.
	local WeaponDamageValue MinDamagePreview, MaxDamagePreview;

	// It seems that passing struct values as out parameters to a function
	// prevents them from being edited by the function,
	// so we need a few extra variables to store the data...
	local int MinPierce, MaxPierce;
	local int MinMitigation, MaxMitigation;
	local int MinMandatoryMitigation, MaxMandatoryMitigation;
	local int MinShred, MaxShred;
	local int NetMitigationMin, NetMitigationMax;

	// Init the WDVs so the helper can correctly calculate how much damage was prevented.
	MinDamagePreview.Damage = MinDamage;
	MaxDamagePreview.Damage = MaxDamage;

	// Get adjusted mitigation, piercing, shred, and minimum mitigation
	// for the attack's minimum damage.
	MinMitigation = OriginalMitigation;
	MinPierce = OriginalPierce;
	MinMandatoryMitigation = 0;
	MinShred = OriginalShred;
	if (Function'XComGame.CHHelpers.TriggerAdjustArmorMitigation' != none)
	{
		class'CHHelpers'.static.GetCDO().TriggerAdjustArmorMitigation(
			MinDamage,
			MinMitigation,
			MinPierce,
			MinMandatoryMitigation, // Starts at 0
			MinShred,
			TestEffectParams,
			WepDamEffect,
			// Tells the event handlers that this is a minimum damage preview.
			// (The absence of a game state tells them it's *a* damage preview.)
			true
		);
	}
	MinDamagePreview.Spread = MinMitigation;
	MinDamagePreview.Pierce = MinPierce;
	MinDamagePreview.PlusOne = MinMandatoryMitigation - AppliedMandatoryMitigationMin;
	MinDamagePreview.Shred = MinShred;
	
	// Now do the same for the attack's maximum damage.
	MaxMitigation = OriginalMitigation;
	MaxPierce = OriginalPierce;
	MaxMandatoryMitigation = 0;
	MaxShred = OriginalShred;
	if (Function'XComGame.CHHelpers.TriggerAdjustArmorMitigation' != none)
	{
		class'CHHelpers'.static.GetCDO().TriggerAdjustArmorMitigation(
			MaxDamage,
			MaxMitigation,
			MaxPierce,
			MaxMandatoryMitigation, // Starts at 0
			MaxShred,
			TestEffectParams,
			WepDamEffect
		);
	}
	MaxDamagePreview.Spread = MaxMitigation;
	MaxDamagePreview.Pierce = MaxPierce;
	MaxDamagePreview.PlusOne = MaxMandatoryMitigation - AppliedMandatoryMitigationMax;
	MaxDamagePreview.Shred = MaxShred;

	// Now that we're done adjusting the raw values, let's crunch them into real-(game)-world outcomes!
	`TRACE("About to call CalculateMitigatedDamagePreview. Min/MaxMitigation:" @ MinMitigation $ "/" $ MaxMitigation $ ", Min/MaxMandatoryMitigation:" @ MinDamagePreview.PlusOne $ "/" $ MaxDamagePreview.PlusOne $ ", Min/MaxDamage:" @ MinDamage $ "/" $ MaxDamage);
	if (Function'XComGame.CHHelpers.CalculateMitigatedDamagePreview' != none)
	{
		class'CHHelpers'.static.CalculateMitigatedDamagePreview(
			TestEffectParams.TargetStateObjectRef,
			MinDamagePreview,
			MaxDamagePreview,
			AllowsShield,
			MinDamage,
			MaxDamage,
			NetMitigationMin,
			NetMitigationMax
		);
	}
	else
	{
		CalculateMitigatedDamagePreview(
			TestEffectParams.TargetStateObjectRef,
			MinDamagePreview,
			MaxDamagePreview,
			AllowsShield,
			MinDamage,
			MaxDamage,
			NetMitigationMin,
			NetMitigationMax
		);
	}

	// ... And prepare our output data!
	AppliedMandatoryMitigationMin += min(MinMandatoryMitigation, abs(NetMitigationMin));
	AppliedMandatoryMitigationMax += min(MaxMandatoryMitigation, abs(NetMitigationMax));
	MinDamage = NetMitigationMin;
	MaxDamage = NetMitigationMax;
}

/**
 * Tigrik: Add missing damage modifiers. Account for CHL #923
 * 
 * Applies pre-default (Highlander) damage modifier effects to both attacking and defending units,
 * updating the provided damage breakdown structures for normal and critical damage.
 *
 * This function mirrors the behavior of the Community Highlander damage pipeline by executing
 * {@code GetPreDefaultAttackingDamageModifier_CH} and
 * {@code GetPreDefaultDefendingDamageModifier_CH} for all active effects on the source and target.
 * It accumulates incremental damage changes, tracks per-effect contributions, and updates the
 * {@code DamageBreakdown} structures accordingly.
 *
 * The function operates on both normal and critical hit contexts by temporarily modifying
 * {@code ApplyEffectParameters.AbilityResultContext.HitResult}. It computes delta-based changes
 * using running ("current") damage values to ensure correct stacking behavior, then truncates
 * the final differences to match XCOM 2�s integer damage handling.
 *
 * Damage contributions are recorded into {@code NormalDamage} and {@code CritDamage} via macros
 * (e.g. {@code ADDDAMITEM}), which merge or insert labeled {@code DamageInfo} entries.
 *
 * Notes:
 * - Uses truncation (not rounding) when finalizing damage differences for consistency with base game logic.
 * - May produce per-effect sums that do not exactly match total damage due to truncation.
 * - Relies on Highlander-specific CH functions; effects not implementing them will contribute 0.
 * - Modifies {@code DamageItem} and {@code DamageItemCrit} as working buffers during iteration.
 *
 * @param History                Game state history used to resolve effect states.
 * @param SourceUnit             The attacking unit whose effects may modify outgoing damage.
 * @param Target                 The damageable target (may or may not be a unit).
 * @param AbilityState           The ability being evaluated for damage preview.
 * @param ApplyEffectParameters  Effect application context, including hit result state (modified during execution).
 * @param DamageItem             Working structure for normal damage contributions (modified in-place).
 * @param DamageItemCrit         Working structure for critical damage contributions (modified in-place).
 * @param NormalDamage           Accumulated breakdown of normal damage (updated in-place).
 * @param CritDamage             Accumulated breakdown of critical damage (updated in-place).
 * @param WepDamEffect           Weapon damage effect context (passed to CH modifier functions; may be unused).
 * @param NewGameState           Optional game state for simulation context (may be none).
 */
static function ApplyPreDefaultDamageModifierEffects(
	XComGameStateHistory History,
	XComGameState_Unit SourceUnit,
	Damageable Target,
	XComGameState_Ability AbilityState,
	out EffectAppliedData ApplyEffectParameters,
	out DamageInfo DamageItem,
	out DamageInfo DamageItemCrit,
	out DamageBreakdown NormalDamage, 
	out DamageBreakdown CritDamage,
	X2Effect_ApplyWeaponDamage WepDamEffect,
	optional XComGameState NewGameState)
{
	local XComGameState_Unit TargetUnit;
	local XComGameState_Effect EffectState;
	local X2Effect_Persistent EffectTemplate;
	local StateObjectReference EffectRef;
	local float CurDamageMin, CurDamageMax, CurDamageCritMin, CurDamageCritMax;
	local float NormalModMin, NormalModMax;
	local float CritModMin, CritModMax;
	local int InitDamageMin, InitDamageMax, InitDamageCritMin, InitDamageCritMax;
	local int Difference;
	local string AbilityName;
	local int i;

	AbilityName = AbilityState.GetMyFriendlyName();

	`TRACE_ENTRY("AbilityState.GetMyFriendlyName():" @ AbilityName $ ", NormalDamage:" @ DamageBreakdownToString(NormalDamage) $ ", CritDamage:" @ DamageBreakdownToString(CritDamage));

	InitDamageMin = DamageItem.Min;
	InitDamageMax = DamageItem.Max;
	InitDamageCritMin = DamageItemCrit.Min;
	InitDamageCritMax = DamageItemCrit.Max;

	CurDamageMin = DamageItem.Min;
	CurDamageMax = DamageItem.Max;
	CurDamageCritMin = DamageItemCrit.Min;
	CurDamageCritMax = DamageItemCrit.Max;


	if (SourceUnit != none)
	{
		foreach SourceUnit.AffectedByEffects(EffectRef)
		{
			EffectState = XComGameState_Effect(History.GetGameStateForObjectID(EffectRef.ObjectID));
			EffectTemplate = EffectState.GetX2Effect();

			DamageItem.Label=EffectTemplate.GetSpecialDamageMessageName();
			DamageItemCrit.Label=DamageItem.Label;

			ApplyEffectParameters.AbilityResultContext.HitResult = eHit_Success;

			NormalModMin = EffectTemplate.GetPreDefaultAttackingDamageModifier_CH(
				EffectState, SourceUnit, Target, AbilityState,
				ApplyEffectParameters, NormalDamage.Min, WepDamEffect, NewGameState);

			NormalModMax = EffectTemplate.GetPreDefaultAttackingDamageModifier_CH(
				EffectState, SourceUnit, Target, AbilityState,
				ApplyEffectParameters, NormalDamage.Max, WepDamEffect, NewGameState);

			CurDamageMin += NormalModMin;
			CurDamageMax += NormalModMax;

			DamageItem.Min = int(NormalModMin);
			DamageItem.Max = int(NormalModMax);

			ApplyEffectParameters.AbilityResultContext.HitResult = eHit_Crit;

			CritModMin = EffectTemplate.GetPreDefaultAttackingDamageModifier_CH(
				EffectState, SourceUnit, Target, AbilityState,
				ApplyEffectParameters, NormalDamage.Min + CritDamage.Min, WepDamEffect, NewGameState);

			CritModMax = EffectTemplate.GetPreDefaultAttackingDamageModifier_CH(
				EffectState, SourceUnit, Target, AbilityState,
				ApplyEffectParameters, NormalDamage.Max + CritDamage.Max, WepDamEffect, NewGameState);

			DamageItemCrit.Min = int(CritModMin - NormalModMin);
			DamageItemCrit.Max = int(CritModMax - NormalModMax);

			CurDamageCritMin += CritModMin;
			CurDamageCritMax += CritModMax;
			
			`ADDDAMITEM(Normal);
			DamageItem=DamageItemCrit;
			`ADDDAMITEM(Crit);
			`TRACE("Adjusted for SourceUnit.AffectedByEffects. AbilityState.GetMyFriendlyName():" @ AbilityName $ ", NormalDamage:" @ DamageBreakdownToString(NormalDamage) $ ", CritDamage:" @ DamageBreakdownToString(CritDamage));
		}
	}

	TargetUnit = XComGameState_Unit(Target);
	if (TargetUnit != none)
	{
		foreach TargetUnit.AffectedByEffects(EffectRef)
		{
			EffectState = XComGameState_Effect(History.GetGameStateForObjectID(EffectRef.ObjectID));
			EffectTemplate = EffectState.GetX2Effect();
			DamageItem.Label=EffectTemplate.GetSpecialDamageMessageName();
			DamageItemCrit.Label=DamageItem.Label;
			
			ApplyEffectParameters.AbilityResultContext.HitResult = eHit_Success;

			NormalModMin = EffectTemplate.GetPreDefaultDefendingDamageModifier_CH(
				EffectState, SourceUnit, TargetUnit, AbilityState,
				ApplyEffectParameters, NormalDamage.Min, WepDamEffect, NewGameState);

			NormalModMax = EffectTemplate.GetPreDefaultDefendingDamageModifier_CH(
				EffectState, SourceUnit, TargetUnit, AbilityState,
				ApplyEffectParameters, NormalDamage.Max, WepDamEffect, NewGameState);

			CurDamageMin += NormalModMin;
			CurDamageMax += NormalModMax;

			DamageItem.Min = int(NormalModMin);
			DamageItem.Max = int(NormalModMax);

			ApplyEffectParameters.AbilityResultContext.HitResult = eHit_Crit;

			CritModMin = EffectTemplate.GetPreDefaultDefendingDamageModifier_CH(
				EffectState, SourceUnit, TargetUnit, AbilityState,
				ApplyEffectParameters, NormalDamage.Min + CritDamage.Min, WepDamEffect, NewGameState);

			CritModMax = EffectTemplate.GetPreDefaultDefendingDamageModifier_CH(
				EffectState, SourceUnit, TargetUnit, AbilityState,
				ApplyEffectParameters, NormalDamage.Max + CritDamage.Max, WepDamEffect, NewGameState);

			DamageItemCrit.Min = int(CritModMin - NormalModMin);
			DamageItemCrit.Max = int(CritModMax - NormalModMax);

			CurDamageCritMin += CritModMin;
			CurDamageCritMax += CritModMax;

			`ADDDAMITEM(Normal);
			DamageItem=DamageItemCrit;
			`ADDDAMITEM(Crit);
			`TRACE("Adjusted for TargetUnit.AffectedByEffects. AbilityState.GetMyFriendlyName():" @ AbilityName $ ", NormalDamage:" @ DamageBreakdownToString(NormalDamage) $ ", CritDamage:" @ DamageBreakdownToString(CritDamage));
		}
	}

	// Truncate rather than use `Round()` for consistency with how XCOM 2
	// handles float -> int conversion in most cases. Note that this may
	// result in the sum of the shot modifiers not adding up to the overall
	// damage modifier, but damage is generally shown as a range anyway.
			
	// Issue #1099
	// Truncate the change in damage rather than the final damage itself.

	Difference = CurDamageMin - InitDamageMin;
	DamageItem.Min = InitDamageMin + Difference;

	Difference = CurDamageMax - InitDamageMax;
	DamageItem.Max = InitDamageMax + Difference;

	Difference = CurDamageCritMin - InitDamageCritMin;
	DamageItemCrit.Min = InitDamageCritMin + Difference;

	Difference = CurDamageCritMax - InitDamageCritMax;
	DamageItemCrit.Max = InitDamageCritMax + Difference;

	`TRACE("After truncating damage. DamageItem:" @ DamageInfoToString(DamageItem) $ ", DamageItemCrit:" @ DamageInfoToString(DamageItemCrit));
	`TRACE_EXIT("AbilityState.GetMyFriendlyName():" @ AbilityName $ ", NormalDamage:" @ DamageBreakdownToString(NormalDamage) $ ", CritDamage:" @ DamageBreakdownToString(CritDamage));
}

/**
 * Tigrik: Add missing damage modifiers. Account for CHL #923
 * 
 * Applies post-default (Highlander) damage modifier effects to both attacking and defending units,
 * updating the provided damage breakdown structures for normal and critical damage.
 *
 * This function mirrors the behavior of the Community Highlander damage pipeline by executing
 * {@code GetPreDefaultAttackingDamageModifier_CH} and
 * {@code GetPreDefaultDefendingDamageModifier_CH} for all active effects on the source and target.
 * It accumulates incremental damage changes, tracks per-effect contributions, and updates the
 * {@code DamageBreakdown} structures accordingly.
 *
 * The function operates on both normal and critical hit contexts by temporarily modifying
 * {@code ApplyEffectParameters.AbilityResultContext.HitResult}. It computes delta-based changes
 * using running ("current") damage values to ensure correct stacking behavior, then truncates
 * the final differences to match XCOM 2�s integer damage handling.
 *
 * Damage contributions are recorded into {@code NormalDamage} and {@code CritDamage} via macros
 * (e.g. {@code ADDDAMITEM}), which merge or insert labeled {@code DamageInfo} entries.
 *
 * Notes:
 * - Uses truncation (not rounding) when finalizing damage differences for consistency with base game logic.
 * - May produce per-effect sums that do not exactly match total damage due to truncation.
 * - Relies on Highlander-specific CH functions; effects not implementing them will contribute 0.
 * - Modifies {@code DamageItem} and {@code DamageItemCrit} as working buffers during iteration.
 *
 * @param History                Game state history used to resolve effect states.
 * @param SourceUnit             The attacking unit whose effects may modify outgoing damage.
 * @param Target                 The damageable target (may or may not be a unit).
 * @param AbilityState           The ability being evaluated for damage preview.
 * @param ApplyEffectParameters  Effect application context, including hit result state (modified during execution).
 * @param DamageItem             Working structure for normal damage contributions (modified in-place).
 * @param DamageItemCrit         Working structure for critical damage contributions (modified in-place).
 * @param NormalDamage           Accumulated breakdown of normal damage (updated in-place).
 * @param CritDamage             Accumulated breakdown of critical damage (updated in-place).
 * @param WepDamEffect           Weapon damage effect context (passed to CH modifier functions; may be unused).
 * @param NewGameState           Optional game state for simulation context (may be none).
 */
static function ApplyPostDefaultDamageModifierEffects(
	XComGameStateHistory History,
	XComGameState_Unit SourceUnit,
	Damageable Target,
	XComGameState_Ability AbilityState,
	out EffectAppliedData ApplyEffectParameters,
	out DamageInfo DamageItem,
	out DamageInfo DamageItemCrit,
	out DamageBreakdown NormalDamage, 
	out DamageBreakdown CritDamage,
	X2Effect_ApplyWeaponDamage WepDamEffect,
	optional XComGameState NewGameState)
{
	local XComGameState_Unit TargetUnit;
	local XComGameState_Effect EffectState;
	local X2Effect_Persistent EffectTemplate;
	local StateObjectReference EffectRef;
	local float CurDamageMin, CurDamageMax, CurDamageCritMin, CurDamageCritMax;
	local float NormalModMin, NormalModMax;
	local float CritModMin, CritModMax;
	local int InitDamageMin, InitDamageMax, InitDamageCritMin, InitDamageCritMax;
	local int Difference;
	local string AbilityName;
	local int i;

	AbilityName = AbilityState.GetMyFriendlyName();

	`TRACE_ENTRY("AbilityState.GetMyFriendlyName():" @ AbilityName $ ", NormalDamage:" @ DamageBreakdownToString(NormalDamage) $ ", CritDamage:" @ DamageBreakdownToString(CritDamage));

	InitDamageMin = DamageItem.Min;
	InitDamageMax = DamageItem.Max;
	InitDamageCritMin = DamageItemCrit.Min;
	InitDamageCritMax = DamageItemCrit.Max;

	CurDamageMin = DamageItem.Min;
	CurDamageMax = DamageItem.Max;
	CurDamageCritMin = DamageItemCrit.Min;
	CurDamageCritMax = DamageItemCrit.Max;


	if (SourceUnit != none)
	{
		foreach SourceUnit.AffectedByEffects(EffectRef)
		{
			EffectState = XComGameState_Effect(History.GetGameStateForObjectID(EffectRef.ObjectID));
			EffectTemplate = EffectState.GetX2Effect();

			DamageItem.Label=EffectTemplate.GetSpecialDamageMessageName();
			DamageItemCrit.Label=DamageItem.Label;

			ApplyEffectParameters.AbilityResultContext.HitResult = eHit_Success;

			NormalModMin = EffectTemplate.GetPostDefaultAttackingDamageModifier_CH(
				EffectState, SourceUnit, Target, AbilityState,
				ApplyEffectParameters, NormalDamage.Min, WepDamEffect, NewGameState);

			NormalModMax = EffectTemplate.GetPostDefaultAttackingDamageModifier_CH(
				EffectState, SourceUnit, Target, AbilityState,
				ApplyEffectParameters, NormalDamage.Max, WepDamEffect, NewGameState);

			CurDamageMin += NormalModMin;
			CurDamageMax += NormalModMax;

			DamageItem.Min = int(NormalModMin);
			DamageItem.Max = int(NormalModMax);

			ApplyEffectParameters.AbilityResultContext.HitResult = eHit_Crit;

			CritModMin = EffectTemplate.GetPostDefaultAttackingDamageModifier_CH(
				EffectState, SourceUnit, Target, AbilityState,
				ApplyEffectParameters, NormalDamage.Min + CritDamage.Min, WepDamEffect, NewGameState);

			CritModMax = EffectTemplate.GetPostDefaultAttackingDamageModifier_CH(
				EffectState, SourceUnit, Target, AbilityState,
				ApplyEffectParameters, NormalDamage.Max + CritDamage.Max, WepDamEffect, NewGameState);

			// The crit row is relative to the already truncated normal damage bonus.
			DamageItemCrit.Min = int(CritModMin) - DamageItem.Min;
			DamageItemCrit.Max = int(CritModMax) - DamageItem.Max;

			CurDamageCritMin += CritModMin;
			CurDamageCritMax += CritModMax;
			
			`ADDDAMITEM(Normal);
			DamageItem=DamageItemCrit;
			`ADDDAMITEM(Crit);
			`TRACE("Adjusted for SourceUnit.AffectedByEffects. AbilityState.GetMyFriendlyName():" @ AbilityName $ ", NormalDamage:" @ DamageBreakdownToString(NormalDamage) $ ", CritDamage:" @ DamageBreakdownToString(CritDamage));
		}
	}

	TargetUnit = XComGameState_Unit(Target);
	if (TargetUnit != none)
	{
		foreach TargetUnit.AffectedByEffects(EffectRef)
		{
			EffectState = XComGameState_Effect(History.GetGameStateForObjectID(EffectRef.ObjectID));
			EffectTemplate = EffectState.GetX2Effect();
			DamageItem.Label=EffectTemplate.GetSpecialDamageMessageName();
			DamageItemCrit.Label=DamageItem.Label;
			
			ApplyEffectParameters.AbilityResultContext.HitResult = eHit_Success;

			NormalModMin = EffectTemplate.GetPostDefaultDefendingDamageModifier_CH(
				EffectState, SourceUnit, TargetUnit, AbilityState,
				ApplyEffectParameters, NormalDamage.Min, WepDamEffect, NewGameState);

			NormalModMax = EffectTemplate.GetPostDefaultDefendingDamageModifier_CH(
				EffectState, SourceUnit, TargetUnit, AbilityState,
				ApplyEffectParameters, NormalDamage.Max, WepDamEffect, NewGameState);

			CurDamageMin += NormalModMin;
			CurDamageMax += NormalModMax;

			DamageItem.Min = int(NormalModMin);
			DamageItem.Max = int(NormalModMax);

			ApplyEffectParameters.AbilityResultContext.HitResult = eHit_Crit;

			CritModMin = EffectTemplate.GetPostDefaultDefendingDamageModifier_CH(
				EffectState, SourceUnit, TargetUnit, AbilityState,
				ApplyEffectParameters, NormalDamage.Min + CritDamage.Min, WepDamEffect, NewGameState);

			CritModMax = EffectTemplate.GetPostDefaultDefendingDamageModifier_CH(
				EffectState, SourceUnit, TargetUnit, AbilityState,
				ApplyEffectParameters, NormalDamage.Max + CritDamage.Max, WepDamEffect, NewGameState);

			DamageItemCrit.Min = int(CritModMin) - DamageItem.Min;
			DamageItemCrit.Max = int(CritModMax) - DamageItem.Max;

			CurDamageCritMin += CritModMin;
			CurDamageCritMax += CritModMax;

			`ADDDAMITEM(Normal);
			DamageItem=DamageItemCrit;
			`ADDDAMITEM(Crit);
			`TRACE("Adjusted for TargetUnit.AffectedByEffects. AbilityState.GetMyFriendlyName():" @ AbilityName $ ", NormalDamage:" @ DamageBreakdownToString(NormalDamage) $ ", CritDamage:" @ DamageBreakdownToString(CritDamage));
		}
	}

	// Truncate rather than use `Round()` for consistency with how XCOM 2
	// handles float -> int conversion in most cases. Note that this may
	// result in the sum of the shot modifiers not adding up to the overall
	// damage modifier, but damage is generally shown as a range anyway.
			
	// Issue #1099
	// Truncate the change in damage rather than the final damage itself.

	Difference = CurDamageMin - InitDamageMin;
	DamageItem.Min = InitDamageMin + Difference;

	Difference = CurDamageMax - InitDamageMax;
	DamageItem.Max = InitDamageMax + Difference;

	Difference = CurDamageCritMin - InitDamageCritMin;
	DamageItemCrit.Min = InitDamageCritMin + Difference;

	Difference = CurDamageCritMax - InitDamageCritMax;
	DamageItemCrit.Max = InitDamageCritMax + Difference;

	`TRACE("After truncating damage. DamageItem:" @ DamageInfoToString(DamageItem) $ ", DamageItemCrit:" @ DamageInfoToString(DamageItemCrit));
	`TRACE_EXIT("AbilityState.GetMyFriendlyName():" @ AbilityName $ ", NormalDamage:" @ DamageBreakdownToString(NormalDamage) $ ", CritDamage:" @ DamageBreakdownToString(CritDamage));
}

/**
 * Converts a DamageBreakdown struct into a human-readable string representation.
 *
 * This function manually serializes all fields of the DamageBreakdown, including
 * nested DamageInfo entries within the InfoList array. The output format is
 * similar to Java's toString(), making it useful for debugging and logging.
 *
 * Example output:
 * DamageBreakdown{Min=2, Max=5, Bonus=1, InfoList=[{Label="Base", Min=2, Max=4}, {Label="Modifier", Min=3, Max=5}]}
 *
 * @param DB The DamageBreakdown instance to convert.
 * @return A string containing all values from the struct, including nested array elements.
 */
static function string DamageBreakdownToString(DamageBreakdown DB)
{
	local string Result;
	local int i;

	Result = "DamageBreakdown{";

	// Top-level fields
	Result $= "Min=" $ string(DB.Min) $ ", ";
	Result $= "Max=" $ string(DB.Max) $ ", ";
	Result $= "Bonus=" $ string(DB.Bonus) $ ", ";

	// InfoList
	Result $= "InfoList=[";

	for (i = 0; i < DB.InfoList.Length; i++)
	{
		Result $= DamageInfoToString(DB.InfoList[i]);

		if (i < DB.InfoList.Length - 1)
		{
			Result $= ", ";
		}
	}

	Result $= "]";

	Result $= "}";

	return Result;
}

/**
 * Converts a DamageInfo struct into a human-readable string representation.
 *
 * Serializes all fields of the DamageInfo struct, including Label, Min, and Max.
 * The output format is compact and intended for debugging or logging purposes.
 *
 * Example output:
 * {Label="Base", Min=2, Max=4}
 *
 * @param Info The DamageInfo instance to convert.
 * @return A string containing all values from the struct.
 */
static function string DamageInfoToString(DamageInfo Info)
{
	return "{Label=\"" $ Info.Label $ "\", Min=" $ string(Info.Min) $ ", Max=" $ string(Info.Max) $ "}";
}

// TODO: Delete this function when CHL PR #1567 is released
// Helper function to calculate mitigated damage for ShotWings/ShotHUD.
// Quick reminder: Spread holds mitigation, PlusOne holds minimum mitigation. 
static simulated function CalculateMitigatedDamagePreview(StateObjectReference Target, WeaponDamageValue MinDamageValue, WeaponDamageValue MaxDamageValue, int AllowsShield, out int MinDamage, out int MaxDamage, out int NetMitigationMin, out int NetMitigationMax)
{
	local XComGameStateHistory History;
	local XComGameState_Unit TargetUnit;
	local int TargetShields;
	local int MandatoryDamage;
	local int GuaranteedDamageMin, GuaranteedDamageMax;
	
	History = `XCOMHISTORY;

	if (MinDamageValue.Spread == 0 && MaxDamageValue.Spread == 0 || Target.ObjectId == 0)
	{
		return;
	}

	TargetUnit = XComGameState_Unit(History.GetGameStateForObjectId(Target.ObjectID));
	if (TargetUnit == none)
	{
		return;
	}

	if (!class'X2Effect_ApplyWeaponDamage'.default.NO_MINIMUM_DAMAGE) // Account for issue #321
	{
		MandatoryDamage = 1;
	}
	else
	{
		MandatoryDamage = 0;
	}
	GuaranteedDamageMin = MandatoryDamage;
	GuaranteedDamageMax = MandatoryDamage;

	// If shields are applicable and not subject to mitigation,
	// then we are never guaranteed HP damage, but always
	// guaranteed shield damage so let's preview that.
	if (AllowsShield > 0 && !class'X2Effect_ApplyWeaponDamage'.default.ARMOR_BEFORE_SHIELD) // From issue #743
	{
		TargetShields = TargetUnit.GetCurrentStat(eStat_ShieldHP);
	}
	if (TargetShields > MandatoryDamage)
	{
		GuaranteedDamageMin = min(MinDamage, TargetShields);
		GuaranteedDamageMax = min(MaxDamage, TargetShields);
	}
	
	// This is a bit condensed from the real damage calculator, so to summarize:
	// 1. Subtract piercing from mitigation.
	// 2. Don't let mitigation drop below the minimum mitigation.
	// 3. Now subtract mitigation from damage.
	// 4. Make sure damage is *at least* the guaranteed damage for this attack.
	MinDamage = max(MinDamage - max(MinDamageValue.Spread - MinDamageValue.Pierce, MinDamageValue.PlusOne), min(GuaranteedDamageMin, MinDamage));
	MaxDamage = max(MaxDamage - max(MaxDamageValue.Spread - MaxDamageValue.Pierce, MaxDamageValue.PlusOne), min(GuaranteedDamageMax, MaxDamage));

	// Net mitigation for ShotWings: How much damage did the armor actually prevent?
	NetMitigationMin = MinDamage - MinDamageValue.Damage;
	NetMitigationMax = MaxDamage - MaxDamageValue.Damage;
}

`MCM_STATIC_VERSION_CHECKER();

static function bool Get_SHOW_MITIGATION()
{
	return `GET_MCM_VAR(SHOW_MITIGATION);
}
