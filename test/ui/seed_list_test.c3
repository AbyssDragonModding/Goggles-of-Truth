// Tests for goggles::ui::seed_list (src/ui/seed_list.c3): the seed list's model and update (rows loaded, each row's
// Play, Rebuild and Remove, the Remove question and its answer, a deleted seed leaving the list) and the texts it
// shows. The rows' widgets need a Raven window and aren't made here (the UI script's `click seed_row_delete seed_row N`
// does).
module goggles::tests::ui::seed_list;
import goggles::ui::seed_list;
import std::core::string;

<* Three seeds, newest first: one switched on with its saves in the game, one off, one legacy-named and off. *>
fn SeedList loaded_list() @local
{
	SeedList list;
	list.init(mem);
	SeedListRow[3] rows = {
		{ .seed_name = "GoT_111", .folder = "mods/GoT_111", .switched_on = true, .saves_in_game = true },
		{ .seed_name = "GoT_222", .folder = "mods/_GoT_222", .switched_on = false, .saves_in_game = false },
		{ .seed_name = "GogglesOfTruth_333", .folder = "mods/_GogglesOfTruth_333", .switched_on = false, .saves_in_game = false },
	};
	SeedListCommand command = list.update({ .kind = SEEDS_LOADED, .rows = &rows });
	assert(command.kind == NOTHING);
	return list;
}

fn void loading_copies_the_rows_and_asks_for_them_to_be_shown() @test
{
	SeedList list = loaded_list();
	defer list.free();
	assert(list.rows.len() == 3);
	assert(list.rows[1].seed_name == "GoT_222" && list.rows[1].folder == "mods/_GoT_222");
	assert(list.rows_dirty, "the rows on screen weren't marked to be made again");
	// loading again replaces the rows
	SeedListRow[1] fewer = { { .seed_name = "GoT_9", .folder = "mods/GoT_9", .switched_on = true } };
	list.rows_dirty = false;
	list.update({ .kind = SEEDS_LOADED, .rows = &fewer });
	assert(list.rows.len() == 1 && list.rows[0].seed_name == "GoT_9" && list.rows_dirty);
	// no target: no rows
	list.update({ .kind = SEEDS_LOADED });
	assert(list.rows.len() == 0);
}

fn void play_and_rebuild_name_their_own_row() @test
{
	SeedList list = loaded_list();
	defer list.free();
	SeedListCommand play = list.update({ .kind = PLAY_PRESSED, .row = 1 });
	assert(play.kind == PLAY_SEED && play.seed_name == "GoT_222");
	SeedListCommand rebuild = list.update({ .kind = REBUILD_PRESSED, .row = 2 });
	assert(rebuild.kind == REBUILD_SEED && rebuild.seed_name == "GogglesOfTruth_333");
	assert(rebuild.folder == "mods/_GogglesOfTruth_333");
	// a click that arrives after the list got shorter does nothing
	assert(list.update({ .kind = PLAY_PRESSED, .row = 3 }).kind == NOTHING);
	assert(list.update({ .kind = REBUILD_PRESSED, .row = 99 }).kind == NOTHING);
	assert(list.update({ .kind = DELETE_PRESSED, .row = 3 }).kind == NOTHING);
}

fn void delete_asks_first_and_deletes_only_after_yes() @test
{
	SeedList list = loaded_list();
	defer list.free();
	SeedListCommand ask = list.update({ .kind = DELETE_PRESSED, .row = 1 });
	assert(ask.kind == ASK_TO_DELETE && ask.seed_name == "GoT_222" && ask.folder == "mods/_GoT_222");
	SeedListCommand delete = list.update({ .kind = DELETE_ANSWERED, .confirmed = true });
	assert(delete.kind == DELETE_SEED && delete.seed_name == "GoT_222" && delete.folder == "mods/_GoT_222");
	// the question is answered: a second answer does nothing
	assert(list.update({ .kind = DELETE_ANSWERED, .confirmed = true }).kind == NOTHING);
	// the folder went to the Recycle Bin: its row leaves the list, the others stay in order
	list.rows_dirty = false;
	list.update({ .kind = SEED_DELETED, .folder = "mods/_GoT_222" });
	assert(list.rows.len() == 2 && list.rows_dirty);
	assert(list.rows[0].seed_name == "GoT_111" && list.rows[1].seed_name == "GogglesOfTruth_333");
}

fn void answering_no_deletes_nothing() @test
{
	SeedList list = loaded_list();
	defer list.free();
	assert(list.update({ .kind = DELETE_PRESSED, .row = 2 }).kind == ASK_TO_DELETE);
	assert(list.update({ .kind = DELETE_ANSWERED, .confirmed = false }).kind == NOTHING);
	// and a later yes without a new question does nothing either
	assert(list.update({ .kind = DELETE_ANSWERED, .confirmed = true }).kind == NOTHING);
	assert(list.rows.len() == 3);
	// an answer with no question at all
	SeedList fresh = loaded_list();
	defer fresh.free();
	assert(fresh.update({ .kind = DELETE_ANSWERED, .confirmed = true }).kind == NOTHING);
}

fn void a_seed_whose_saves_are_in_the_game_is_removed_after_yes_too() @test
{
	SeedList list = loaded_list();
	defer list.free();
	// its saves go with it (saves::remove_seed copies them into its folder first)
	SeedListCommand ask = list.update({ .kind = DELETE_PRESSED, .row = 0 });
	assert(ask.kind == ASK_TO_DELETE && ask.seed_name == "GoT_111");
	SeedListCommand remove = list.update({ .kind = DELETE_ANSWERED, .confirmed = true });
	assert(remove.kind == DELETE_SEED && remove.folder == "mods/GoT_111");
}

fn void a_yes_counts_only_for_a_seed_still_in_the_list() @test
{
	SeedList list = loaded_list();
	defer list.free();
	assert(list.update({ .kind = DELETE_PRESSED, .row = 1 }).kind == ASK_TO_DELETE);
	// the seeds were read again meanwhile, without that folder
	SeedListRow[1] others = { { .seed_name = "GoT_111", .folder = "mods/GoT_111", .switched_on = true } };
	list.update({ .kind = SEEDS_LOADED, .rows = &others });
	assert(list.update({ .kind = DELETE_ANSWERED, .confirmed = true }).kind == NOTHING);
}

fn void deleting_a_folder_not_in_the_list_changes_nothing() @test
{
	SeedList list = loaded_list();
	defer list.free();
	list.rows_dirty = false;
	list.update({ .kind = SEED_DELETED, .folder = "mods/GoT_404" });
	assert(list.rows.len() == 3 && !list.rows_dirty);
}

fn void rows_say_whether_the_seed_is_on_and_has_the_saves() @test
{
	assert(seed_list::row_state_text(true, true) == "Playing (its saves are in the game)");
	assert(seed_list::row_state_text(true, false) == "Switched on");
	assert(seed_list::row_state_text(false, true) == "Its saves are in the game");
	assert(seed_list::row_state_text(false, false) == "");
}

fn void the_remove_question_names_the_seed_and_says_it_can_be_restored() @test => @pool()
{
	String question = seed_list::delete_question_text(tmem, "GoT_222", false, false);
	assert(question.starts_with("Remove GoT_222?"));
	assert(question.contains(seed_list::RECYCLE_BIN_NAME) && question.contains("every save of this seed") && question.contains("get it back"));
	assert(question.contains("Other seeds and their saves aren't touched"));
	assert(!question.contains("switched on") && !question.contains("in the game now"));
	String playing = seed_list::delete_question_text(tmem, "GoT_111", true, true);
	assert(playing.contains("It is switched on") && playing.contains("Its save slots are in the game now"));
	assert(seed_list::deleted_log_text(tmem, "GoT_222").starts_with("Removed GoT_222: "));
}
