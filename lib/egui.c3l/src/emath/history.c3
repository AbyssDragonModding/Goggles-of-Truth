<*
 A time series of recent values (Rust: `emath::History<T>`), as the generic module `emath::history {Type}`:
 `History{float} h = history::new{float}(2, 100, 1.0f);` ... `h.free();`.
*>
module emath::history <Type>;
import emath, std::collections::deque;

<* One `(time, value)` sample (Rust yields these as tuples). *>
struct HistoryEntry
{
	double time;
	Type value;
}

<*
 This struct tracks recent values of some time series (Rust: `History<T>`).

 It can be used as a smoothing filter for e.g. latency, fps etc,
 or to show a log or graph of recent events.

 It has a minimum and maximum length, as well as a maximum storage time.
 * The minimum length is to ensure you have enough data for an estimate.
 * The maximum length is to make sure the history doesn't take up too much space.
 * The maximum age is to make sure the estimate isn't outdated.

 Time difference between values can be zero, but never negative.

 This can be used for things like smoothed averages (for e.g. FPS)
 or for smoothed velocity (e.g. mouse pointer speed).
 All times are in seconds.

 C3: owns memory, call `free()`. Read it through the methods (Rust keeps the fields private).
*>
struct History
{
	<*
	 In elements, i.e. of `samples.len()`.
	 The length is initially zero, but once past `min_length` will not shrink below it.
	*>
	sz min_length;
	<* In elements, i.e. of `samples.len()`. *>
	sz max_length;
	<* In seconds. *>
	float max_age_secs;
	<* Total number of elements seen ever. *>
	ulong count;
	<*
	 (time, value) pairs, oldest front, newest back.
	 Time difference between values can be zero, but never negative.
	*>
	Deque{HistoryEntry} samples;
}

<*
 Keep between `min_len` and `max_len` samples, none older than `max_age` seconds once past `min_len`
 (Rust: `History::new(min_len..max_len, max_age)`).

 Example:
 ```
 // Drop events that are older than one second,
 // as long we keep at least two events. Never keep more than a hundred events.
 History{float} h = history::new{float}(2, 100, 1.0);
 defer h.free();
 h.add(now, 40.0);
 h.add(now, 44.0);
 assert(h.average()!! == 42.0); // before adding anything it is NOT_ENOUGH_DATA
 ```
*>
fn History new(sz min_len, sz max_len, float max_age, Allocator allocator = mem)
{
	History h = { .min_length = min_len, .max_length = max_len, .max_age_secs = max_age };
	h.samples.init(allocator);
	return h;
}

<* Release the sample storage. *>
fn void History.free(&self) => self.samples.free();

<* The most samples kept (Rust: `History::max_len`). *>
fn sz History.max_len(&self) => self.max_length;
<* The oldest a sample may get, in seconds (Rust: `History::max_age`). *>
fn float History.max_age(&self) => self.max_age_secs;
<* True if no samples are kept (Rust: `History::is_empty`). *>
fn bool History.is_empty(&self) => self.samples.is_empty();
<* Current number of values kept in history (Rust: `History::len`). *>
fn sz History.len(&self) => self.samples.len();
<*
 Total number of values seen.
 Includes those that have been discarded due to `max_len` or `max_age` (Rust: `History::total_count`).
*>
fn ulong History.total_count(&self) => self.count;

<*
 The newest value (Rust: `History::latest`).
 @return? emath::NOT_ENOUGH_DATA
*>
fn Type? History.latest(&self)
{
	if (self.samples.is_empty()) return emath::NOT_ENOUGH_DATA~;
	return self.samples.last().value;
}

<*
 Pointer to the newest value (Rust: `History::latest_mut`).
 @return? emath::NOT_ENOUGH_DATA
*>
fn Type*? History.latest_mut(&self)
{
	if (self.samples.is_empty()) return emath::NOT_ENOUGH_DATA~;
	return &self.samples.last_ref().value;
}

<* Amount of time, in seconds, contained from start to end in this `History` (Rust: `History::duration`). *>
fn float History.duration(&self)
{
	if (self.samples.len() < 1) return 0.0f;
	return (float)(self.samples.last().time - self.samples.first().time);
}

<*
 `(time, value)` pairs, oldest first; usable with `foreach` (Rust: `History::iter`).
 Time difference between values can be zero, but never negative.
*>
fn HistoryIter History.iter(&self) => { self };
<* The values, oldest first; usable with `foreach` (Rust: `History::values`). *>
fn HistoryValues History.values(&self) => { self };

<* Remove every sample (Rust: `History::clear`). *>
fn void History.clear(&self) => self.samples.clear();

<*
 Add a sample. Values must be added with a monotonically increasing time, or at least not decreasing
 (Rust: `History::add`).
*>
fn void History.add(&self, double now, Type value)
{
	self.count++;
	self.samples.push({ now, value });
	self.flush(now);
}

<*
 Mean time difference between values in this `History`, in seconds (Rust: `History::mean_time_interval`).

 @return? emath::NOT_ENOUGH_DATA
*>
fn float? History.mean_time_interval(&self)
{
	sz n = self.samples.len();
	if (n < 2) return emath::NOT_ENOUGH_DATA~;
	return (float)(self.samples.last().time - self.samples.first().time) / (float)(n - 1);
}

<*
 Mean number of samples per second (Rust: `History::rate`).
 @return? emath::NOT_ENOUGH_DATA
*>
fn float? History.rate(&self) => 1.0f / self.mean_time_interval()!;

<*
 Remove samples that are too old: those beyond `max_len` and those older than `max_age` (while more
 than `min_len` remain) (Rust: `History::flush`).
*>
fn void History.flush(&self, double now)
{
	while (self.samples.len() > self.max_length) (void)self.samples.pop_first(); // non-empty: cannot fail
	double oldest_allowed_time = now - (double)self.max_age_secs;
	while (self.min_length < self.samples.len() && self.samples.first().time < oldest_allowed_time)
	{
		(void)self.samples.pop_first(); // non-empty: cannot fail
	}
}

<* The sum of the values (Rust: `History::sum`). *>
fn Type History.sum(&self) @if($defined((Type){} + (Type){}))
{
	Type total = {};
	foreach (v : self.values()) total += v;
	return total;
}

<*
 The mean of the values (Rust: `History::average`).
 @return? emath::NOT_ENOUGH_DATA
*>
fn Type? History.average(&self) @if($defined((Type){} + (Type){}) &&& $defined((Type){} / 1.0f))
{
	sz n = self.samples.len();
	if (n == 0) return emath::NOT_ENOUGH_DATA~;
	return self.sum() / (float)n;
}

<*
 Average times rate.
 If you are keeping track of individual sizes of things (e.g. bytes),
 this will estimate the bandwidth (bytes per second) (Rust: `History::bandwidth`).

 @return? emath::NOT_ENOUGH_DATA
*>
fn Type? History.bandwidth(&self) @if($defined((Type){} + (Type){}) &&& $defined((Type){} * 1.0f))
{
	return self.average()! * self.rate()!;
}

<*
 Calculate a smooth velocity (per second) over the entire time span.
 Calculated as the last value minus the first value over the elapsed time between them
 (Rust: `History::velocity`).

 @return? emath::NOT_ENOUGH_DATA
*>
fn Type? History.velocity(&self) @if($defined((Type){} - (Type){}) &&& $defined((Type){} / 1.0f))
{
	if (self.samples.len() < 1) return emath::NOT_ENOUGH_DATA~;
	HistoryEntry first = self.samples.first();
	HistoryEntry last = self.samples.last();
	float dt = (float)(last.time - first.time);
	if (dt <= 0.0f) return emath::NOT_ENOUGH_DATA~;
	return (last.value - first.value) / dt;
}

<* A `foreach`-able view of a History's `(time, value)` samples, oldest first. *>
struct HistoryIter
{
	History* history;
}
<* Number of samples. *>
fn sz HistoryIter.len(&self) @operator(len) => self.history.samples.len();
<* The sample at `index`, 0 = oldest. *>
fn HistoryEntry HistoryIter.get(&self, sz index) @operator([]) => self.history.samples[index];

<* A `foreach`-able view of a History's values, oldest first. *>
struct HistoryValues
{
	History* history;
}
<* Number of values. *>
fn sz HistoryValues.len(&self) @operator(len) => self.history.samples.len();
<* The value at `index`, 0 = oldest. *>
fn Type HistoryValues.get(&self, sz index) @operator([]) => self.history.samples[index].value;
