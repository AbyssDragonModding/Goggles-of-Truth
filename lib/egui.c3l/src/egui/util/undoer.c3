<*
 A simple undo system (egui/src/util/undoer.rs).

 `Undoer{State}` stores copies of a state and creates undo points automatically: when the state has been
 stable for `stable_time` seconds, or every `auto_save_interval` seconds while it keeps changing.
 Feed it the current state every frame with `feed_state`.

 `State` needs equality (`==`, or an `equals(State)` method) and, if it owns memory, `State.clone(Allocator)`
 and `State.free(Allocator)` (or `State.free()`) methods: the undoer keeps its own copies, allocated with the
 allocator it was created with (default `mem`), and frees them.
 Rust: `Undoer<State: Clone + PartialEq>`. Free an undoer with `free()` (Rust: `Drop`).
*>
module egui::undoer;
import std::collections::list;

<* Settings of an `Undoer`. Rust: `egui::util::undoer::Settings`. *>
struct Settings
{
	<* Maximum number of undos. If your state is resource intensive, you should keep this low. Default: 100 *>
	sz max_undos;
	<* When that state hasn't changed for this many seconds, create a new undo point (if one is needed). Default: 1.0 seconds. *>
	float stable_time;
	<*
	 If the state is changing so often that we never get to `stable_time`, then still create a save point
	 every `auto_save_interval` seconds, so we have something to undo to. Default: 30 seconds.
	*>
	float auto_save_interval;
}

<* The default settings: 100 undos, 1 s stable time, 30 s auto-save interval. Rust: `Settings::default()`. *>
const Settings DEFAULT_SETTINGS = { 100, 1.0f, 30.0f };

<* `undo`/`redo` found no state to go to (Rust: `None`). *>
excuse NOTHING_TO_UNDO;

<* Undo system parameterized by the state it stores. Rust: `Undoer<State>`. *>
module egui::undoer <State>;
import std::collections::list;

<* Represents how the current state is changing. Rust: the private `Flux<State>`. *>
struct Flux @private
{
	double start_time;
	double latest_change_time;
	State latest_state;
}

<*
 Automatic undo system. Every frame you feed it the most recent state. The undoer compares it with the latest
 undo point and if there is a change it may create a new undo point. It follows two simple rules:

 1) If the state has changed since the latest undo point, but has remained stable for `stable_time` seconds, a
    new undo point is created.
 2) If the state does not stabilize within `auto_save_interval` seconds, an undo point is created.

 Rule 1 will make sure an undo point is not created until you _stop_ dragging that slider. Rule 2 will make sure
 that you will get some undo points even if you are constantly changing the state.

 Rust: `egui::util::undoer::Undoer<State>`; create with `undoer::with_settings` or `{}` + `init`.
*>
struct Undoer
{
	Settings settings;  // see `Settings`
	List{State} undos;  // new undoes are added to the back; two adjacent undo points are never equal
	List{State} redos;  // stores redos immediately after a sequence of undos; gets cleared every time the state changes
	bool has_flux;  // is `flux` set (Rust: `Option<Flux>`)
	Flux flux;  // how the state is changing right now
	Allocator allocator;  // owns the lists and the stored states (null until `init`: then `mem`)
}

macro bool state_eq(State* a, State* b) @private
{
	$if $defined(a.equals(*b)):
		return a.equals(*b);
	$else
		return *a == *b;
	$endif
}

macro State state_clone(Allocator allocator, State* s) @private
{
	$if $defined(s.clone(allocator)):
		return s.clone(allocator);
	$else
		return *s;
	$endif
}

macro void state_free(Allocator allocator, State* s) @private
{
	$if $defined(s.free(allocator)):
		s.free(allocator);
	$else
		$if $defined(s.free()):
			s.free();
		$endif
	$endif
}

<*
 Set the settings and the allocator of the stored states (only needed for a zero-initialized Undoer;
 `with_settings` and `default_` do this). Rust: `Undoer::default()`.
*>
fn void Undoer.init(&self, Settings settings = undoer::DEFAULT_SETTINGS, Allocator allocator = mem)
{
	self.settings = settings;
	self.ensure_init(allocator);
}

<* Initialise the lists with `allocator` unless already done (a zero-initialized Undoer then uses `mem`). *>
fn void Undoer.ensure_init(&self, Allocator allocator = mem) @private
{
	if (self.allocator) return;
	self.allocator = allocator;
	self.undos.init(allocator);
	self.redos.init(allocator);
}

<* Free the stored states. *>
fn void Undoer.free(&self)
{
	foreach (&s : self.undos) state_free(self.allocator, s);
	foreach (&s : self.redos) state_free(self.allocator, s);
	self.undos.free();
	self.redos.free();
	self.clear_flux();
}

fn void Undoer.clear_flux(&self) @private
{
	if (self.has_flux) state_free(self.allocator, &self.flux.latest_state);
	self.has_flux = false;
}

<* Number of states that can be undone to (for debugging). *>
fn sz Undoer.undo_count(&self) => self.undos.len();
<* Number of states that can be redone to (for debugging). *>
fn sz Undoer.redo_count(&self) => self.redos.len();

<* A deep copy (Rust: `Clone`), allocated with `allocator`; free it with `free()`. The flux is not copied. *>
fn Undoer Undoer.clone(&self, Allocator allocator = mem)
{
	Undoer copy;
	copy.init(self.settings, allocator);
	foreach (&s : self.undos) copy.undos.push(state_clone(allocator, s));
	foreach (&s : self.redos) copy.redos.push(state_clone(allocator, s));
	return copy;
}

<* Do we have an undo point different from the given state? Rust: `Undoer::has_undo`. *>
fn bool Undoer.has_undo(&self, State* current_state)
{
	switch (self.undos.len())
	{
		case 0: return false;
		case 1: return !state_eq(&self.undos[0], current_state);
		default: return true;
	}
}

<* Is there a state to redo to? Rust: `Undoer::has_redo`. *>
fn bool Undoer.has_redo(&self, State* current_state)
{
	if (self.redos.is_empty() || self.undos.is_empty()) return false;
	return state_eq(&self.undos[self.undos.len() - 1], current_state);
}

<* Return true if the state is currently changing. Rust: `Undoer::is_in_flux`. *>
fn bool Undoer.is_in_flux(&self) => self.has_flux;

<*
 Undo: the state to go back to (owned by the undoer, valid until its next change), or a fault if there is none.
 Rust: `Undoer::undo` (returns `Option<&State>`).
*>
fn State*? Undoer.undo(&self, State* current_state)
{
	if (!self.has_undo(current_state)) return NOTHING_TO_UNDO~;
	self.ensure_init();
	self.clear_flux();
	sz n = self.undos.len();
	if (state_eq(&self.undos[n - 1], current_state))
	{
		self.redos.push(self.undos.pop()!!);
	}
	else
	{
		self.redos.push(state_clone(self.allocator, current_state));
	}
	// Note: we keep the undo point intact.
	if (self.undos.is_empty()) return NOTHING_TO_UNDO~;
	return &self.undos[self.undos.len() - 1];
}

<* Redo: the state to go forward to, or a fault if there is none. Rust: `Undoer::redo`. *>
fn State*? Undoer.redo(&self, State* current_state)
{
	if (!self.undos.is_empty() && !state_eq(&self.undos[self.undos.len() - 1], current_state))
	{
		// State changed since the last undo, redos should be cleared.
		self.clear_redos();
		return NOTHING_TO_UNDO~;
	}
	if (self.redos.is_empty()) return NOTHING_TO_UNDO~;
	self.ensure_init();
	self.undos.push(self.redos.pop()!!);
	return &self.undos[self.undos.len() - 1];
}

fn void Undoer.clear_redos(&self) @private
{
	foreach (&s : self.redos) state_free(self.allocator, s);
	self.redos.clear();
}

<* Add an undo point if, and only if, there has been a change since the latest undo point. Rust: `Undoer::add_undo`. *>
fn void Undoer.add_undo(&self, State* current_state)
{
	self.ensure_init();
	if (self.undos.is_empty() || !state_eq(&self.undos[self.undos.len() - 1], current_state))
	{
		self.undos.push(state_clone(self.allocator, current_state));
	}
	while (self.undos.len() > self.settings.max_undos)
	{
		State old = self.undos.pop_first()!!;
		state_free(self.allocator, &old);
	}
	self.clear_flux();
}

<*
 Call this as often as you want (e.g. every frame) and the undoer will determine if a new undo point should
 be created. `current_time` is in seconds. Rust: `Undoer::feed_state`.
*>
fn void Undoer.feed_state(&self, double current_time, State* current_state)
{
	if (self.undos.is_empty())
	{
		// First time feed_state is called: always create an undo point.
		self.add_undo(current_state);
		return;
	}
	if (state_eq(&self.undos[self.undos.len() - 1], current_state))
	{
		self.clear_flux();
		return;
	}
	self.clear_redos();
	self.ensure_init();
	if (!self.has_flux)
	{
		self.flux = { current_time, current_time, state_clone(self.allocator, current_state) };
		self.has_flux = true;
		return;
	}
	if (state_eq(&self.flux.latest_state, current_state))
	{
		float time_since_latest_change = (float)(current_time - self.flux.latest_change_time);
		if (time_since_latest_change >= self.settings.stable_time) self.add_undo(current_state);
	}
	else
	{
		float time_since_flux_start = (float)(current_time - self.flux.start_time);
		if (time_since_flux_start >= self.settings.auto_save_interval)
		{
			self.add_undo(current_state);
		}
		else
		{
			self.flux.latest_change_time = current_time;
			state_free(self.allocator, &self.flux.latest_state);
			self.flux.latest_state = state_clone(self.allocator, current_state);
		}
	}
}

<* An undoer with the given settings, storing its states in `allocator`; free it with `free()`. Rust: `Undoer::with_settings`. *>
fn Undoer with_settings(Settings settings, Allocator allocator = mem)
{
	Undoer u;
	u.init(settings, allocator);
	return u;
}

<* An undoer with the default settings, storing its states in `allocator`; free it with `free()`. Rust: `Undoer::default()`. *>
fn Undoer default_(Allocator allocator = mem) => with_settings(undoer::DEFAULT_SETTINGS, allocator);
