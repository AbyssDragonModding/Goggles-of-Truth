// Tests for goggles::logic::progressive (src/logic/progressive.c3): the two Zig tests of src/logic/progressive.zig,
// plus a pin of every line's key, display name, tiers and pickup in the Zig order (they feed placement and the
// spoiler log, so any drift must fail here).
module goggles::tests::logic::progressive;
import goggles::logic::progressive;

fn void every_line_has_two_or_three_tiers_and_unique_keys() @test
{
	foreach (i, chain : progressive::chains)
	{
		assert(chain.tiers.len >= 2 && chain.tiers.len <= 3);
		foreach (other : progressive::chains[i + 1..])
		{
			assert(chain.key != other.key);
		}
		foreach (tier : chain.tiers)
		{
			Chain* owner = progressive::chain_of_tier_item(tier.key);
			assert(owner != null);
			assert(owner.key == chain.key);
		}
	}
	Chain* hookshot = progressive::chain_of_progressive_item("Progressive_Hookshot");
	assert(hookshot != null);
	assert(hookshot.tiers[1].key == "Longshot");
	assert(progressive::chain_of_progressive_item("Hookshot") == null);
	Chain* strength = progressive::chain_of_progressive_item("Progressive_Strength");
	assert(strength != null);
	assert(strength.chest_needs_one_copy());
	assert(strength.chest_fallback_tier().key == "Gauntlet_Silver");
	Chain* scale = progressive::chain_of_ground_pickup_item("Item_Prog_Scale");
	assert(scale != null);
	assert(scale.key == "Progressive_Scale");
	assert(progressive::chain_of_ground_pickup_item("Item_Scale_Silver") == null);
}

fn void ground_pickup_items_are_short_unique_and_named_item() @test
{
	foreach (i, chain : progressive::chains)
	{
		// pickups.max_key_item_name: a longer generated item crashed its item get
		assert(chain.ground_pickup_item.len <= 25);
		assert(chain.ground_pickup_item.starts_with("Item_"));
		foreach (other : progressive::chains[i + 1..])
		{
			assert(chain.ground_pickup_item != other.ground_pickup_item);
		}
	}
}

// Pins every line exactly as the Zig `chains` table, in its order: "key|display|pickup item|pickup model|tier:pouch,...".
fn void lines_match_the_zig_table_in_order() @test
{
	String[8] expected_lines = {
		"Progressive_Ocarina|Progressive Ocarina|Item_Prog_Ocarina|Pouch_Ocarina_Fairy|Ocarina_Fairy:Item_Ocarina_Fairy,Ocarina_Time:Item_Ocarina_Time,",
		"Progressive_Hookshot|Progressive Hookshot|Item_Prog_Hookshot|Item_Hookshot|Hookshot:Item_Hookshot,Longshot:Item_Longshot,",
		"Progressive_Strength|Progressive Strength Upgrade|Item_Prog_Strength|Item_Gauntlet_Goron|Gauntlet_Goron:Armor_Child_Gauntlet_Goron,Gauntlet_Silver:Armor_Adult_Gauntlet_Silver,Gauntlet_Gold:Armor_Adult_Gauntlet_Gold,",
		"Progressive_Scale|Progressive Scale|Item_Prog_Scale|Item_Scale_Silver|Scale_Silver:Item_Scale_Silver,Scale_Gold:Item_Scale_Gold,",
		"Progressive_Wallet|Progressive Wallet|Item_Prog_Wallet|Item_Wallet_Medium|Wallet_Medium:Item_Wallet_Medium,Wallet_Large:Item_Wallet_Large,",
		"Progressive_BombBag|Progressive Bomb Bag|Item_Prog_BombBag|Item_BombBag_Small|BombBag_Small:Item_BombBag_Small,BombBag_Medium:Item_BombBag_Medium,BombBag_Large:Item_BombBag_Large,",
		"Progressive_BulletBag|Progressive Deku Seed Bag|Item_Prog_BulletBag|Item_BulletBag_Medium|BulletBag_Medium:Item_BulletBag_Medium,BulletBag_Large:Item_BulletBag_Large,",
		"Progressive_Quiver|Progressive Quiver|Item_Prog_Quiver|Item_Quiver_Medium|Quiver_Medium:Item_Quiver_Medium,Quiver_Large:Item_Quiver_Large,",
	};
	assert(progressive::chains.len == expected_lines.len);
	@pool()
	{
		foreach (i, chain : progressive::chains)
		{
			DString line = dstring::temp();
			line.appendf("%s|%s|%s|%s|", chain.key, chain.display_name, chain.ground_pickup_item, chain.ground_pickup_model);
			foreach (tier : chain.tiers) line.appendf("%s:%s,", tier.key, tier.pouch_actor);
			assert(line.str_view() == expected_lines[i], "line %d: %s", i, line.str_view());
		}
	};
}

fn void two_tier_chests_fall_back_to_the_first_tier() @test
{
	Chain* hookshot = progressive::chain_of_progressive_item("Progressive_Hookshot");
	assert(!hookshot.chest_needs_one_copy());
	assert(hookshot.chest_fallback_tier() == &hookshot.tiers[0]);
	assert(progressive::chain_of_tier_item("Gauntlet_Gold").key == "Progressive_Strength");
	assert(progressive::chain_of_tier_item("Progressive_Strength") == null);
	assert(progressive::chain_of_tier_item("") == null);
}

// Lookups compare text, not pointers: keys built at run time (as read from settings or files) must still be found.
fn void lookups_find_keys_built_at_run_time() @test
{
	@pool()
	{
		String progressive_key = "Progressive_Quiver".tcopy();
		String tier_key = "Quiver_Large".tcopy();
		String pickup_item = "Item_Prog_Quiver".tcopy();
		assert(progressive::chain_of_progressive_item(progressive_key) == &progressive::chains[7]);
		assert(progressive::chain_of_tier_item(tier_key) == &progressive::chains[7]);
		assert(progressive::chain_of_ground_pickup_item(pickup_item) == &progressive::chains[7]);
	};
}

<*
 Swimming Requires Bronze Scale's lines (new in 0.9.0): the same lines in the same order, but the scale line is
 Bronze, Silver, Gold with the Bronze Scale's ground pickup; without the setting, the game's lines.
*>
fn void the_bronze_scale_line_only_changes_the_scales() @test
{
	Chain[] plain = progressive::lines(false);
	Chain[] bronze = progressive::lines(true);
	assert(plain.ptr == &progressive::chains[0] && plain.len == bronze.len);
	foreach (i, chain : bronze)
	{
		assert(chain.key == plain[i].key);
		if (chain.key != "Progressive_Scale")
		{
			assert(chain.tiers.len == plain[i].tiers.len && chain.ground_pickup_model == plain[i].ground_pickup_model);
			continue;
		}
		assert(chain.tiers.len == 3 && plain[i].tiers.len == 2);
		assert(chain.tiers[0].key == progressive::BRONZE_SCALE_KEY);
		assert(chain.tiers[1].key == plain[i].tiers[0].key && chain.tiers[2].key == plain[i].tiers[1].key);
		assert(chain.ground_pickup_model == progressive::BRONZE_SCALE_ACTOR);
	}
	assert(progressive::chain_of_tier_item_in(bronze, progressive::BRONZE_SCALE_KEY).key == "Progressive_Scale");
	assert(progressive::chain_of_tier_item_in(plain, progressive::BRONZE_SCALE_KEY) == null);
	assert(progressive::chain_of_progressive_item_in(bronze, "Progressive_Scale").tiers.len == 3);
}
