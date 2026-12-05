//! The curated reward events (rando/world.py EVENT_LOCATIONS). Each entry patches every "give item" node in its
//! flows whose item parameter equals `vanilla` (optionally only through sub-flow `via`), or, when `events` is
//! given, exactly the named events (OotrR's gift lists: every branch of one gift gets the same item; a price is
//! the Business Scrub's purchase Price, checked and kept for the price setting).
//!
//! `done_flags` are for the Checklist tab's Track save (EventLocation.done_flags). The minigames whose prize the
//! game decides by what the player owns (Bombchu Bowling, Horseback Archery, the Big Poe buyer, the frogs' bug game,
//! Biggoron) set no flag of their own, so they have none.

const std = @import("std");
const world = @import("world.zig");
const EventLocation = world.EventLocation;

pub const event_locations = [_]EventLocation{
    .{
        .name = "Song from Impa",
        .flows = &.{ "Dm_MelodyGet_Zelda" },
        .vanilla = "Item_Melody_ZeldaLullaby",
        .category = .song,
        .rule = .song_impa,
        .done_flags = &.{ "HavePlayedEvent.Dm_MelodyGet_Zelda" },
    },
    .{
        .name = "Song from Malon",
        .flows = &.{ "Dm_MelodyGet_Epona" },
        .vanilla = "Item_Melody_EponaSong",
        .category = .song,
        .rule = .song_malon,
        .done_flags = &.{ "HavePlayedEvent.Dm_MelodyGet_Epona" },
    },
    .{
        .name = "Song from Saria",
        .flows = &.{ "Dm_MelodyGet_Saria" },
        .vanilla = "Item_Melody_SariaSong",
        .category = .song,
        .rule = .song_saria,
        .done_flags = &.{ "HavePlayedEvent.Dm_MelodyGet_Saria" },
    },
    .{
        .name = "Song from Royal Familys Tomb",
        .flows = &.{ "Dm_MelodyGet_Sun_03" },
        .vanilla = "Item_Melody_SunSong",
        .category = .song,
        .rule = .song_tomb,
        .done_flags = &.{ "HavePlayedEvent.Dm_MelodyGet_Sun_03" },
    },
    .{
        .name = "Song from Windmill",
        .flows = &.{ "Dm_MelodyGet_Storm" },
        .vanilla = "Item_Melody_StormSong",
        .category = .song,
        .rule = .song_windmill,
        .done_flags = &.{ "HavePlayedEvent.Dm_MelodyGet_Storm" },
    },
    .{
        .name = "Song from Ocarina of Time",
        .flows = &.{ "Dm_MelodyGet_Time" },
        .vanilla = "Item_Melody_TimeSong",
        .category = .song,
        .rule = .song_oot,
        .done_flags = &.{ "HavePlayedEvent.Dm_MelodyGet_Time" },
    },
    .{
        .name = "HF Ocarina of Time",
        .flows = &.{ "Dm_MelodyGet_Time" },
        .vanilla = "Item_Ocarina_Time",
        .category = .ocarina,
        .rule = .oot_gift,
        .done_flags = &.{ "HavePlayedEvent.Dm_MelodyGet_Time" },
    },
    .{
        .name = "Sheik in Forest",
        .flows = &.{ "Dm_MelodyGet_Forest" },
        .vanilla = "Item_Melody_ForestMinuet",
        .category = .song,
        .rule = .song_minuet,
        .done_flags = &.{ "HavePlayedEvent.Dm_MelodyGet_Forest" },
    },
    .{
        .name = "Sheik in Crater",
        .flows = &.{ "Dm_MelodyGet_Fire" },
        .vanilla = "Item_Melody_FireBolero",
        .category = .song,
        .rule = .song_bolero,
        .done_flags = &.{ "HavePlayedEvent.Dm_MelodyGet_Fire" },
    },
    .{
        .name = "Sheik in Ice Cavern",
        .flows = &.{ "Dm_MelodyGet_Water" },
        .vanilla = "Item_Melody_WaterSerenade",
        .category = .song,
        .rule = .song_serenade,
        .done_flags = &.{ "HavePlayedEvent.Dm_MelodyGet_Water" },
    },
    .{
        .name = "Sheik in Kakariko",
        .flows = &.{ "Dm_MelodyGet_Shadow" },
        .vanilla = "Item_Melody_ShadowNocturne",
        .category = .song,
        .rule = .song_nocturne,
        .done_flags = &.{ "HavePlayedEvent.Dm_MelodyGet_Shadow" },
    },
    .{
        .name = "Sheik at Colossus",
        .flows = &.{ "Dm_MelodyGet_Spilit" },
        .vanilla = "Item_Melody_SpiritRequiem",
        .category = .song,
        .rule = .song_requiem,
        .done_flags = &.{ "HavePlayedEvent.Dm_MelodyGet_Spilit" },
    },
    .{
        .name = "Sheik at Temple",
        .flows = &.{ "Dm_MelodyGet_Shine" },
        .vanilla = "Item_Melody_LightPrelude",
        .category = .song,
        .rule = .song_prelude,
        .done_flags = &.{ "HavePlayedEvent.Dm_MelodyGet_Shine" },
    },
    .{
        .name = "Queen Gohma (Kokiri Emerald)",
        .flows = &.{ "Dm_Kokiri_0130" },
        .vanilla = "Item_Stone_Forest",
        .category = .reward,
        .rule = .deku_done,
        .done_flags = &.{ "HavePlayedEvent.Dm_Kokiri_0130" },
    },
    .{
        .name = "King Dodongo (Goron Ruby)",
        .flows = &.{ "Dm_DeathMtTrail_0025" },
        .vanilla = "Item_Stone_Fire",
        .category = .reward,
        .rule = .dodongo_done,
        .done_flags = &.{ "HavePlayedEvent.Dm_DeathMtTrail_0025" },
    },
    .{
        .name = "Barinade (Zora Sapphire)",
        .flows = &.{ "Dm_ZoraFountain_0030", "Dm_InsideJabu_Jabu_0030" },
        .vanilla = "Item_Stone_Water",
        .category = .reward,
        .rule = .jabu_done,
        .done_flags = &.{ "HavePlayedEvent.Dm_ZoraFountain_0030", "HavePlayedEvent.Dm_InsideJabu_Jabu_0030" },
    },
    .{
        .name = "Phantom Ganon (Forest Medallion)",
        .flows = &.{ "Dm_Awake_Forest_Get" },
        .vanilla = "Item_Medal_Forest",
        .category = .reward,
        .rule = .forest_done,
        .done_flags = &.{ "HavePlayedEvent.Dm_Awake_Forest_Get" },
    },
    .{
        .name = "Volvagia (Fire Medallion)",
        .flows = &.{ "Dm_Awake_Fire_Get" },
        .vanilla = "Item_Medal_Fire",
        .category = .reward,
        .rule = .fire_done,
        .done_flags = &.{ "HavePlayedEvent.Dm_Awake_Fire_Get" },
    },
    .{
        .name = "Morpha (Water Medallion)",
        .flows = &.{ "Dm_Awake_Water_Get" },
        .vanilla = "Item_Medal_Water",
        .category = .reward,
        .rule = .water_done,
        .done_flags = &.{ "HavePlayedEvent.Dm_Awake_Water_Get" },
    },
    .{
        .name = "Bongo Bongo (Shadow Medallion)",
        .flows = &.{ "Dm_Awake_Shadow_Get" },
        .vanilla = "Item_Medal_Shadow",
        .category = .reward,
        .rule = .shadow_done,
        .done_flags = &.{ "HavePlayedEvent.Dm_Awake_Shadow_Get" },
    },
    .{
        .name = "Twinrova (Spirit Medallion)",
        .flows = &.{ "Dm_Awake_Spirit_Get" },
        .vanilla = "Item_Medal_Spirit",
        .category = .reward,
        .rule = .spirit_done,
        .done_flags = &.{ "HavePlayedEvent.Dm_Awake_Spirit_Get" },
    },
    .{
        .name = "Rauru (Light Medallion)",
        .flows = &.{ "Dm_SageRoom_0005" },
        .vanilla = "Item_Medal_Light",
        .category = .reward,
        .rule = .adult,
        .done_flags = &.{ "HavePlayedEvent.Dm_SageRoom_0005" },
    },
    .{
        // In this remake the Death Mountain summit fairy is the Great Fairy of Magic who gives Din's Fire (her flow,
        // Dm_FairyFountain_Din, turns Kaepora on the trail; Navi at every other fountain says to visit the summit
        // first), and the Hyrule Castle fairy is the Great Fairy of Power (Dm_FairyFountain_Power, the spin attack).
        // Until 0.8.8 the two were swapped from OoT's layout, so each fountain gave the other's item (report: the
        // summit fairy gave Hyrule Castle's item).
        .name = "DMT Great Fairy Reward",
        .flows = &.{ "Dm_FairyFountain_Din" },
        .vanilla = "Item_DinFire",
        .category = .fairy,
        .rule = .fairy_dmt,
        .done_flags = &.{ "Rando_GreatFairyRewardGiven_Din" },
    },
    .{
        .name = "DMC Great Fairy Reward",
        .flows = &.{ "Dm_FairyFountain_Wisdom" },
        .vanilla = "Item_FairyBless_MPDouble",
        .category = .fairy,
        .rule = .fairy_dmc,
        .done_flags = &.{ "Rando_GreatFairyRewardGiven_Wisdom" },
    },
    .{
        .name = "OGC Great Fairy Reward",
        .flows = &.{ "Dm_FairyFountain_Courage" },
        .vanilla = "Item_FairyBless_DefenseDouble",
        .category = .fairy,
        .rule = .fairy_ogc,
        .done_flags = &.{ "Rando_GreatFairyRewardGiven_Courage" },
    },
    .{
        .name = "HC Great Fairy Reward",
        .flows = &.{ "Dm_FairyFountain_Power" },
        .vanilla = "Item_FairyBless_MP",
        .category = .fairy,
        .rule = .fairy_hc,
        .done_flags = &.{ "Rando_GreatFairyRewardGiven_Power" },
    },
    .{
        .name = "ZF Great Fairy Reward",
        .flows = &.{ "Dm_FairyFountain_Frore" },
        .vanilla = "Item_FaroreWind",
        .category = .fairy,
        .rule = .fairy_zf,
        .done_flags = &.{ "Rando_GreatFairyRewardGiven_Frore" },
    },
    .{
        .name = "Colossus Great Fairy Reward",
        .flows = &.{ "Dm_FairyFountain_Nayru" },
        .vanilla = "Item_NayruLove",
        .category = .fairy,
        .rule = .fairy_colossus,
        .done_flags = &.{ "Rando_GreatFairyRewardGiven_Nayru" },
    },
    .{
        .name = "GC Darunias Joy",
        .flows = &.{ "Dm_Goron_0030" },
        .vanilla = "Item_Gauntlet_Goron",
        .category = .npc,
        .rule = .darunia,
        .done_flags = &.{ "HavePlayedEvent.Dm_Goron_0030" },
        .events = &.{
            .{ .event = "Event127", .actor = "Item_Gauntlet_Goron" },
        },
    },
    .{
        .name = "GC Rolling Goron",
        .flows = &.{ "Npc_Goron_006_Child" },
        .vanilla = "Item_BombBag_Medium",
        .category = .npc,
        .rule = .rolling_goron,
        .done_flags = &.{ "GoronCity_GetBombBag_fromGoron006" },
        .upgrade_ok = true,
        .events = &.{
            .{ .event = "Event58", .actor = "Item_BombBag_Medium" },
            .{ .event = "Event92", .actor = "Item_BombBag_Large" },
        },
    },
    .{
        .name = "LW Target in Woods",
        .flows = &.{ "Dm_LostWood_0040" },
        .vanilla = "Item_BulletBag_Medium",
        .category = .npc,
        .rule = .lw_target,
        .done_flags = &.{ "LostWood_HitTargetOfDekuScrub_FirstClear" },
        .upgrade_ok = true,
        .events = &.{
            .{ .event = "Event30", .actor = "Item_BulletBag_Medium" },
            .{ .event = "Event17", .actor = "Item_BulletBag_Large" },
        },
    },
    .{
        .name = "LW Deku Theater Skull Mask",
        .flows = &.{ "LostWood_ScrubForestStageElder_SkullMaskFirst" },
        .vanilla = "Item_StickBag_Medium",
        .category = .npc,
        .rule = .theater_skull,
        .done_flags = &.{ "LostWood_ScrubForestStage_SkullMaskEventLaunched" },
        .upgrade_ok = true,
        .events = &.{
            .{ .event = "Event29", .actor = "Item_StickBag_Medium" },
            .{ .event = "Event32", .actor = "Item_StickBag_Large" },
        },
    },
    .{
        .name = "LW Deku Theater Mask of Truth",
        .flows = &.{ "LostWood_ScrubForestStageElder_TrueMaskFirst" },
        .vanilla = "Item_NutBag_Medium",
        .category = .npc,
        .rule = .theater_truth,
        .done_flags = &.{ "LostWood_ScrubForestStage_TrueMaskEventLaunched" },
        .upgrade_ok = true,
        .events = &.{
            .{ .event = "Event2", .actor = "Item_NutBag_Medium" },
            .{ .event = "Event31", .actor = "Item_NutBag_Large" },
        },
    },
    .{
        .name = "Market Shooting Gallery Reward",
        .flows = &.{ "MiniGame_HitTarget" },
        .vanilla = "Item_BulletBag_Medium",
        .category = .npc,
        .rule = .market_gallery,
        .done_flags = &.{ "MiniGame_HitTarget_HrlCity_Get_BulletBag" },
        .upgrade_ok = true,
        .events = &.{
            .{ .event = "Event241", .actor = "Item_BulletBag_Medium" },
            .{ .event = "Event378", .actor = "Item_BulletBag_Large" },
        },
    },
    .{
        .name = "Kak Shooting Gallery Reward",
        .flows = &.{ "MiniGame_HitTarget" },
        .vanilla = "Item_Quiver_Medium",
        .category = .npc,
        .rule = .kak_gallery,
        .done_flags = &.{ "MiniGame_HitTarget_Kakariko_Get_Quiver" },
        .upgrade_ok = true,
        .events = &.{
            .{ .event = "Event381", .actor = "Item_Quiver_Medium" },
            .{ .event = "Event242", .actor = "Item_Quiver_Large" },
        },
    },
    .{
        .name = "Market Bombchu Bowling Bomb Bag",
        .flows = &.{ "MiniGame_BombchuBowling" },
        .vanilla = "Item_BombBag_Medium",
        .category = .npc,
        .rule = .bowling,
        .upgrade_ok = true,
        .events = &.{
            .{ .event = "Event304", .actor = "Item_BombBag_Medium" },
            .{ .event = "Event306", .actor = "Item_BombBag_Large" },
        },
    },
    .{
        .name = "Market Bombchu Bowling Piece of Heart",
        .flows = &.{ "MiniGame_BombchuBowling" },
        .vanilla = "Obj_Heart_Piece",
        .category = .npc,
        .rule = .bowling,
        .events = &.{
            .{ .event = "Event143", .actor = "Obj_Heart_Piece" },
        },
    },
    .{
        .name = "GF HBA Quiver",
        .flows = &.{ "Minigame_HorsebackArchery" },
        .vanilla = "Item_Quiver_Medium",
        .category = .npc,
        .rule = .hba,
        .upgrade_ok = true,
        .events = &.{
            .{ .event = "Event320", .actor = "Item_Quiver_Medium" },
            .{ .event = "Event319", .actor = "Item_Quiver_Large" },
        },
    },
    .{
        .name = "GF Horseback Archery",
        .flows = &.{ "Minigame_HorsebackArchery" },
        .vanilla = "Obj_Heart_Piece",
        .category = .npc,
        .rule = .hba,
        .events = &.{
            .{ .event = "Event322", .actor = "Obj_Heart_Piece" },
        },
    },
    .{
        .name = "ZD Diving Minigame",
        .flows = &.{ "MiniGame_Diving" },
        .vanilla = "Item_Scale_Silver",
        .category = .npc,
        .rule = .zd_child,
        .done_flags = &.{ "MiniGame_Diving_Cleared" },
        .events = &.{
            .{ .event = "Event21", .actor = "Item_Scale_Silver" },
        },
    },
    .{
        .name = "Kak Anju as Child",
        .flows = &.{ "Minigame_CatchCucco" },
        .vanilla = "Item_Bottle",
        .category = .npc,
        .rule = .kak_child,
        .done_flags = &.{ "MiniGame_CatchCucco_IsCompleted", "Npc_Hylia_049_Child_IsCompleted" },
        .events = &.{
            .{ .event = "Event181", .actor = "Item_Bottle" },
        },
    },
    .{
        .name = "LLR Talons Chickens",
        .flows = &.{ "Minigame_FindOutCucco" },
        .vanilla = "Item_Bottle_Milk",
        .category = .npc,
        .rule = .llr_child,
        .done_flags = &.{ "IsClear_Minigame_FindOutCucco" },
        .events = &.{
            .{ .event = "Event23", .actor = "Item_Bottle_Milk" },
        },
    },
    .{
        .name = "Market Big Poe Bottle",
        .flows = &.{ "Npc_Hylia_048_BottleShop" },
        .vanilla = "Item_Bottle",
        .category = .npc,
        .rule = .big_poes,
        .events = &.{
            .{ .event = "Event329", .actor = "Item_Bottle" },
        },
    },
    .{
        .name = "LH Child Fishing",
        .flows = &.{ "MiniGame_Fishing" },
        .vanilla = "Obj_Heart_Piece",
        .category = .npc,
        .rule = .fishing_child,
        .done_flags = &.{ "MiniGame_Fishing_GetHeartPiece" },
        .events = &.{
            .{ .event = "Event573", .actor = "Obj_Heart_Piece" },
            .{ .event = "Event821", .actor = "Obj_Heart_Piece" },
        },
    },
    .{
        .name = "LH Adult Fishing",
        .flows = &.{ "MiniGame_Fishing" },
        .vanilla = "Item_Scale_Gold",
        .category = .npc,
        .rule = .fishing_adult,
        .done_flags = &.{ "MiniGame_Fishing_GetGoldScale" },
        .events = &.{
            .{ .event = "Event579", .actor = "Item_Scale_Gold" },
            .{ .event = "Event822", .actor = "Item_Scale_Gold" },
        },
    },
    .{
        .name = "LH Lab Dive",
        .flows = &.{ "Npc_Hylia_045_Child" },
        .vanilla = "Obj_Heart_Piece",
        .category = .npc,
        .rule = .lab_dive,
        .done_flags = &.{ "Npc_Hylia_045_HasDived" },
        .events = &.{
            .{ .event = "Event113", .actor = "Obj_Heart_Piece" },
        },
    },
    .{
        .name = "ZR Frogs Song Game",
        .flows = &.{ "MiniGame_FrogTenors" },
        .vanilla = "Obj_Heart_Piece",
        .category = .npc,
        .rule = .frogs,
        .done_flags = &.{ "MiniGame_FrogTenors_SongClear" },
        .events = &.{
            .{ .event = "Event384", .actor = "Obj_Heart_Piece" },
        },
    },
    .{
        .name = "ZR Frogs Bug Game",
        .flows = &.{ "MiniGame_FrogTenors" },
        .vanilla = "Obj_Heart_Piece",
        .category = .npc,
        .rule = .frogs,
        .via = "MushiToriGame",
    },
    .{
        .name = dampe_tour_location,
        .flows = &.{ "Npc_Hylia_Dampe_001" },
        .vanilla = "Obj_Heart_Piece",
        .category = .npc,
        .rule = .graveyard_child,
        .done_flags = &.{ "GraveYard_DiggingHoleTour_Drop_HeartPiece" },
        .events = &.{
            // Only the hand-over. The prize the dig brings up out of the hole first (Event82, asked for by the name
            // Obj_Heart_Piece) can only be one of the actors Dampé holds, and it plays its own rise out of the hole
            // (Act_Dig): any other actor named there stayed hidden (test reports, DIGREWARD1). It keeps that name;
            // its actor, Obj_Heart_Piece_Digging_Hole, is given the placed item's model instead (patches.zig).
            .{ .event = "Event628", .actor = "Obj_Heart_Piece" },
        },
    },
    // No "Graveyard Dampe Race Reward" here: the race's Piece of Heart comes out of the chest at its goal
    // (MiniGame_DampeRace, TreasureBoxState AppearHeartPiece), already the check "Graveyard Chest 1". The entry that
    // was here matched the gravedigging tour's hand-over (Event628, Dm_SY_GetInEvent ..._NotNpc_Dampe), so the race's
    // item replaced the tour's (test report, DIGREWARD1: the tour gave the race's Red Rupee instead of its Hookshot).
    .{
        .name = "LW Skull Kid",
        .flows = &.{ "Npc_SkullKid_Child" },
        .vanilla = "Obj_Heart_Piece",
        .category = .npc,
        .rule = .skull_kid,
        .done_flags = &.{ "Npc_SkullKid_Child_IsGetHeartPiece" },
        .events = &.{
            .{ .event = "Event71", .actor = "Obj_Heart_Piece" },
        },
    },
    .{
        .name = "LW Ocarina Memory Game",
        .flows = &.{ "Npc_SkullKid_Child_02" },
        .vanilla = "Obj_Heart_Piece",
        .category = .npc,
        .rule = .memory_game,
        .done_flags = &.{ "Minigame_SkullKidSession_IsGetHeartPiece" },
        .events = &.{
            .{ .event = "Event24", .actor = "Obj_Heart_Piece" },
        },
    },
    .{
        .name = "Kak Adult Villager Reward",
        .flows = &.{ "Npc_Hylia_001_Adult" },
        .vanilla = "Obj_Heart_Piece",
        .category = .npc,
        .rule = .kak_adult_hook,
        .done_flags = &.{ "Npc_Hylia_001_IsGetHeartPiece" },
        .events = &.{
            .{ .event = "Event4", .actor = "Obj_Heart_Piece" },
        },
    },
    .{
        .name = "Market Lost Dog",
        .flows = &.{ "SubEvent_FindRichard" },
        .vanilla = "Obj_Heart_Piece",
        .category = .npc,
        .rule = .market_child,
        .done_flags = &.{ "SubEvent_FindRichard_GetHeartPiece" },
        .events = &.{
            .{ .event = "Event16", .actor = "Obj_Heart_Piece" },
        },
    },
    .{
        .name = "HC Zeldas Letter",
        .flows = &.{ "Dm_HrlCastle_0050" },
        .vanilla = "Item_ZeldaLetter",
        .category = .quest,
        .rule = .zelda,
        .done_flags = &.{ "HavePlayedEvent.Dm_HrlCastle_0050" },
    },
    .{
        .name = "ToT Light Arrows Cutscene",
        .flows = &.{ "Dm_TimeTemple_0130" },
        .vanilla = "Item_Arrow_Light",
        .category = .quest,
        .rule = .light_arrows,
        .done_flags = &.{ "HavePlayedEvent.Dm_TimeTemple_0130" },
    },
    .{
        .name = "DMT Biggoron",
        .flows = &.{ "Npc_Goron_Biggoron_Adult" },
        .vanilla = "Item_Sword_Biggoron",
        .category = .quest,
        .rule = .biggoron,
    },
    .{
        .name = "HC Malon Egg",
        .flows = &.{ "Goto_HyruleCastle" },
        .vanilla = "Item_WeirdEgg",
        .category = .egg,
        .rule = .hc_child,
        .done_flags = &.{ "HaveTalked_Special.Goto_HyruleCastle_Goto_HyruleCastle_AfterMalonAppear_Event38" },
    },
    .{
        .name = "Hideout Gerudo Membership Card",
        .flows = &.{ "Dm_Gerudo_0025" },
        .vanilla = "Item_Token_Gerudo",
        .category = .npc,
        .rule = .gerudo_card,
        .done_flags = &.{ "HavePlayedEvent.Dm_Gerudo_0025" },
    },
    .{
        .name = "LW Deku Scrub Stick Upgrade",
        .flows = &.{ "Enemy_Scrub_Business_Common" },
        .vanilla = "Item_StickBag_Medium",
        .category = .scrub,
        .rule = .scrub_lw_bridge,
        .done_flags = &.{ "LostWood_Enemy_Scrub_Business_DekuStickPouch_01" },
        .upgrade_ok = true,
        .events = &.{
            .{ .event = "Event322", .actor = "Item_StickBag_Medium", .price = 40 },
            .{ .event = "Event317", .actor = "Item_StickBag_Large", .price = 40 },
            .{ .event = "Event555", .actor = "Item_StickBag_Medium", .price = 40 },
        },
    },
    .{
        .name = "LW Deku Scrub Nut Upgrade",
        .flows = &.{ "Enemy_Scrub_Business_Common" },
        .vanilla = "Item_NutBag_Medium",
        .category = .scrub,
        .rule = .scrub_lw_nuts,
        .done_flags = &.{ "Lostwood_Enemy_Scrub_Business_DekuNutsPouch_01" },
        .upgrade_ok = true,
        .events = &.{
            .{ .event = "Event326", .actor = "Item_NutBag_Medium", .price = 40 },
            .{ .event = "Event318", .actor = "Item_NutBag_Large", .price = 40 },
        },
    },
    .{
        .name = "HF Deku Scrub Piece of Heart",
        .flows = &.{ "Enemy_Scrub_Business_Common" },
        .vanilla = "Obj_Heart_Piece",
        .category = .scrub,
        .rule = .scrub_hf,
        .done_flags = &.{ "HyruleField_Enemy_Scrub_Business_HeartPiece_01" },
        .events = &.{
            .{ .event = "Event645", .actor = "Obj_Heart_Piece", .price = 100 },
        },
    },
    .{
        .name = "DMC Deku Scrub Piece of Heart",
        .flows = &.{ "Enemy_Scrub_Business_Common" },
        .vanilla = "Obj_Heart_Piece",
        .category = .scrub,
        .rule = .scrub_dmc,
        .done_flags = &.{ "DeathMountain_Enemy_Scrub_Business_HeartPiece_01" },
        .events = &.{
            .{ .event = "Event293", .actor = "Obj_Heart_Piece", .price = 100 },
        },
    },
    .{
        .name = "Kak 10 Gold Skulltula Reward",
        .flows = &.{ "GatheringTokenGold" },
        .vanilla = "Item_Wallet_Medium",
        .category = .house,
        .rule = .tokens10,
        .done_flags = &.{ "KakarikoVillage_GatheringTokenGold_GetReward10" },
        .upgrade_ok = true,
        .events = &.{
            .{ .event = "Event398", .actor = "Item_Wallet_Medium" },
        },
    },
    .{
        .name = "Kak 20 Gold Skulltula Reward",
        .flows = &.{ "GatheringTokenGold" },
        .vanilla = "Item_AgonyStone",
        .category = .house,
        .rule = .tokens20,
        .done_flags = &.{ "KakarikoVillage_GatheringTokenGold_GetReward20" },
        .events = &.{
            .{ .event = "Event75", .actor = "Item_AgonyStone" },
        },
    },
    .{
        .name = "Kak 30 Gold Skulltula Reward",
        .flows = &.{ "GatheringTokenGold" },
        .vanilla = "Item_Wallet_Large",
        .category = .house,
        .rule = .tokens30,
        .done_flags = &.{ "KakarikoVillage_GatheringTokenGold_GetReward30" },
        .upgrade_ok = true,
        .events = &.{
            .{ .event = "Event194", .actor = "Item_Wallet_Large" },
        },
    },
    .{
        .name = "Kak 40 Gold Skulltula Reward",
        .flows = &.{ "GatheringTokenGold" },
        .vanilla = "Item_BombchuBundle_Large",
        .category = .house,
        .rule = .tokens40,
        .done_flags = &.{ "KakarikoVillage_GatheringTokenGold_GetReward40" },
        .events = &.{
            .{ .event = "Event200", .actor = "Item_BombchuBundle_Large" },
        },
    },
    .{
        .name = "Kak 50 Gold Skulltula Reward",
        .flows = &.{ "GatheringTokenGold" },
        .vanilla = "Obj_Heart_Piece",
        .category = .house,
        .rule = .tokens50,
        .done_flags = &.{ "KakarikoVillage_GatheringTokenGold_GetReward50" },
        .events = &.{
            .{ .event = "Event219", .actor = "Obj_Heart_Piece" },
        },
    },
};

/// One of Dampé's gravedigging tour dig spots other than the Piece of Heart's (Shuffle Dampe's Dig Spots).
pub const DampeDigSpot = struct {
    /// the check's name (spoiler log, exclusions, Checklist tab)
    name: []const u8,
    /// the soil's instance name in Dampé's flow (Npc_Hylia_Dampe_001, the dig's preparation: SoilInstanceName)
    soil: []const u8,
    /// the new saved Bool set by the first dig at this spot (generator/gamedata.zig adds it, generator/qol.zig sets
    /// it); also what the Checklist tab's Track save reads
    dug_flag: []const u8,
    /// the actor Dampé brings up out of the hole at this spot's first dig: a copy of his Piece of Heart prize
    /// (Obj_Heart_Piece_Digging_Hole) in the spot's item's model (generator/pickups.zig digSpotPrize). Short: the
    /// game crashed on generated actor names over 25 characters (pickups.max_key_item_name).
    prize_actor: []const u8,
};

/// The tour's Piece of Heart check: the spot in front of the Hylian Shield grave (Soil_BigHit_B). An NPC reward, also
/// shuffled with Shuffle Dampe's Dig Spots on (generator/fill.zig isShuffledLocation), so turning on the dig spots
/// shuffles every spot of the tour.
pub const dampe_tour_location = "Graveyard Dampe Gravedigging Tour";

/// Rupees a dig spot check adds to the item pool (the tour's usual prize there).
pub const dampe_dig_spot_vanilla = "Rupee_Blue";

/// The tour's dig spots (dump: Npc_Hylia_Dampe_001, the dig preparation's switch Event433 lists eight plain soils A-H
/// and three "big hit" soils). Soil_BigHit_B in front of the Hylian Shield grave keeps the Piece of Heart check
/// ("Graveyard Dampe Gravedigging Tour", qol.dampePrizeAtShieldGrave), so it isn't one of these.
pub const dampe_dig_spots = [_]DampeDigSpot{
    .{ .name = "Graveyard Dampe Dig Spot A", .soil = "Soil_A", .dug_flag = "Rando_DampeDig_Soil_A", .prize_actor = "Obj_RandoDig_A" },
    .{ .name = "Graveyard Dampe Dig Spot B", .soil = "Soil_B", .dug_flag = "Rando_DampeDig_Soil_B", .prize_actor = "Obj_RandoDig_B" },
    .{ .name = "Graveyard Dampe Dig Spot C", .soil = "Soil_C", .dug_flag = "Rando_DampeDig_Soil_C", .prize_actor = "Obj_RandoDig_C" },
    .{ .name = "Graveyard Dampe Dig Spot D", .soil = "Soil_D", .dug_flag = "Rando_DampeDig_Soil_D", .prize_actor = "Obj_RandoDig_D" },
    .{ .name = "Graveyard Dampe Dig Spot E", .soil = "Soil_E", .dug_flag = "Rando_DampeDig_Soil_E", .prize_actor = "Obj_RandoDig_E" },
    .{ .name = "Graveyard Dampe Dig Spot F", .soil = "Soil_F", .dug_flag = "Rando_DampeDig_Soil_F", .prize_actor = "Obj_RandoDig_F" },
    .{ .name = "Graveyard Dampe Dig Spot G", .soil = "Soil_G", .dug_flag = "Rando_DampeDig_Soil_G", .prize_actor = "Obj_RandoDig_G" },
    .{ .name = "Graveyard Dampe Dig Spot H", .soil = "Soil_H", .dug_flag = "Rando_DampeDig_Soil_H", .prize_actor = "Obj_RandoDig_H" },
    .{ .name = "Graveyard Dampe Big Dig Spot A", .soil = "Soil_BigHit_A", .dug_flag = "Rando_DampeDig_Soil_BigHit_A", .prize_actor = "Obj_RandoDig_BA" },
    .{ .name = "Graveyard Dampe Big Dig Spot C", .soil = "Soil_BigHit_C", .dug_flag = "Rando_DampeDig_Soil_BigHit_C", .prize_actor = "Obj_RandoDig_BC" },
};

/// The dig spot check named `name`, or null.
pub fn dampeDigSpotNamed(name: []const u8) ?*const DampeDigSpot {
    for (&dampe_dig_spots) |*spot| {
        if (std.mem.eql(u8, spot.name, name)) return spot;
    }
    return null;
}

test "Dampe's dig spots: ten, named apart, none the Piece of Heart spot" {
    try std.testing.expectEqual(@as(usize, 10), dampe_dig_spots.len);
    for (dampe_dig_spots, 0..) |spot, i| {
        try std.testing.expect(!std.mem.eql(u8, spot.soil, "Soil_BigHit_B"));
        try std.testing.expect(std.mem.endsWith(u8, spot.dug_flag, spot.soil));
        try std.testing.expect(spot.prize_actor.len <= 25);
        for (dampe_dig_spots[i + 1 ..]) |other| try std.testing.expect(!std.mem.eql(u8, spot.name, other.name));
    }
    try std.testing.expectEqualStrings("Soil_H", dampeDigSpotNamed("Graveyard Dampe Dig Spot H").?.soil);
    try std.testing.expect(dampeDigSpotNamed(dampe_tour_location) == null);
}

test "each Great Fairy location plays the flow of the fairy found at that fountain" {
    // the game's own text: Navi sends Link to the Death Mountain summit fairy first, and she gives Din's Fire
    const expected = [_]struct { location: []const u8, flow: []const u8 }{
        .{ .location = "DMT Great Fairy Reward", .flow = "Dm_FairyFountain_Din" },
        .{ .location = "HC Great Fairy Reward", .flow = "Dm_FairyFountain_Power" },
        .{ .location = "DMC Great Fairy Reward", .flow = "Dm_FairyFountain_Wisdom" },
        .{ .location = "OGC Great Fairy Reward", .flow = "Dm_FairyFountain_Courage" },
        .{ .location = "ZF Great Fairy Reward", .flow = "Dm_FairyFountain_Frore" },
        .{ .location = "Colossus Great Fairy Reward", .flow = "Dm_FairyFountain_Nayru" },
    };
    for (expected) |pair| {
        const location = for (&event_locations) |*candidate| {
            if (std.mem.eql(u8, candidate.name, pair.location)) break candidate;
        } else return error.TestExpectedLocation;
        try std.testing.expectEqual(@as(usize, 1), location.flows.len);
        try std.testing.expectEqualStrings(pair.flow, location.flows[0]);
    }
}
