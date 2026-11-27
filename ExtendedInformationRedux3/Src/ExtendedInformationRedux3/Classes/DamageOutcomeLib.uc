class DamageOutcomeLib extends Object;

struct DamageValueOutcome
{
	var int Damage;
	var float Chance;
};

/**
 * Builds probability distribution for a WeaponDamageValue.
 *
 * Example:
 * (Damage=4, Spread=1, PlusOne=50)
 *
 * Produces:
 * 3 => 0.1667
 * 4 => 0.3333
 * 5 => 0.3333
 * 6 => 0.1667
 */
static function BuildWeaponDamageOutcomes(
	WeaponDamageValue DamageValue,
	out array<DamageValueOutcome> Outcomes
)
{
	local int BaseMin, BaseMax;
	local int Damage;
	local int NumSpreadValues;
	local float SpreadChance;
	local float PlusOneChance;
	local float NoPlusOneChance;

	local DamageValueOutcome Outcome;

	Outcomes.Length = 0;

	BaseMin = DamageValue.Damage - DamageValue.Spread;
	BaseMax = DamageValue.Damage + DamageValue.Spread;

	NumSpreadValues = BaseMax - BaseMin + 1;

	if (NumSpreadValues <= 0)
		return;

	SpreadChance = 1.0 / float(NumSpreadValues);

	PlusOneChance = float(DamageValue.PlusOne) / 100.0;
	NoPlusOneChance = 1.0 - PlusOneChance;

	for (Damage = BaseMin; Damage <= BaseMax; Damage++)
	{
		// Normal roll
		Outcome.Damage = Damage;
		Outcome.Chance = SpreadChance * NoPlusOneChance;
		AddOrMergeOutcome(Outcomes, Outcome);

		// +1 roll
		if (DamageValue.PlusOne > 0)
		{
			Outcome.Damage = Damage + 1;
			Outcome.Chance = SpreadChance * PlusOneChance;
			AddOrMergeOutcome(Outcomes, Outcome);
		}
	}
}

/**
 * Merges identical damage values.
 */
static function AddOrMergeOutcome(
	out array<DamageValueOutcome> Outcomes,
	DamageValueOutcome NewOutcome
)
{
	local int i;

	for (i = 0; i < Outcomes.Length; i++)
	{
		if (Outcomes[i].Damage == NewOutcome.Damage)
		{
			Outcomes[i].Chance += NewOutcome.Chance;
			return;
		}
	}

	Outcomes.AddItem(NewOutcome);
}

/**
 * Convolution of two damage distributions.
 */
static function CombineDamageOutcomes(
	array<DamageValueOutcome> A,
	array<DamageValueOutcome> B,
	out array<DamageValueOutcome> Result
)
{
	local int i, j;
	local DamageValueOutcome Combined;

	Result.Length = 0;

	for (i = 0; i < A.Length; i++)
	{
		for (j = 0; j < B.Length; j++)
		{
			Combined.Damage =
				A[i].Damage +
				B[j].Damage;

			Combined.Chance =
				A[i].Chance *
				B[j].Chance;

			AddOrMergeOutcome(Result, Combined);
		}
	}
}

/**
 * Adds damage item to ALL breakdown outcomes.
 */
static function AddDamageToOutcomes(
	out array<DamageBreakdownOutcome> Outcomes,
	DamageInfo DamageItem
)
{
	local int i;
	local int ExistingIndex;

	for (i = 0; i < Outcomes.Length; i++)
	{
		ExistingIndex =
			Outcomes[i].Damage.InfoList.Find('Label', DamageItem.Label);

		if (ExistingIndex != INDEX_NONE && DamageItem.Label != "")
		{
			Outcomes[i].Damage.InfoList[ExistingIndex].Min += DamageItem.Min;
			Outcomes[i].Damage.InfoList[ExistingIndex].Max += DamageItem.Max;
		}
		else
		{
			Outcomes[i].Damage.InfoList.AddItem(DamageItem);
		}

		Outcomes[i].Damage.Min += DamageItem.Min;
		Outcomes[i].Damage.Max += DamageItem.Max;
	}
}

/**
 * Converts damage value outcomes into DamageBreakdownOutcome array.
 */
static function ConvertDamageValueOutcomes(
	array<DamageValueOutcome> DamageOutcomes,
	out array<DamageBreakdownOutcome> BreakdownOutcomes
)
{
	local int i;
	local DamageBreakdownOutcome BreakdownOutcome;

	BreakdownOutcomes.Length = 0;

	for (i = 0; i < DamageOutcomes.Length; i++)
	{
		BreakdownOutcome.Damage.Min =
			DamageOutcomes[i].Damage;

		BreakdownOutcome.Damage.Max =
			DamageOutcomes[i].Damage;

		BreakdownOutcome.Chance =
			DamageOutcomes[i].Chance;

		BreakdownOutcomes.AddItem(BreakdownOutcome);
	}
}