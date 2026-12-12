// goggles::generator::compressor: compressing the mod's files on several threads.
// Translated from the Zig src/generator/compressor.zig (release 0.8.9).
//
// Compressing the patched files again (zstd level 16) is most of a seed's time, and each file is compressed on its
// own, so the files are shared out over worker threads: each takes the next file not yet taken until none is left,
// the largest first (so no thread starts a big file while the others have run out of work), in a zstd context of its
// own kept from one file to the next (zstd::ReusableCompression says why).
// Every file still comes out exactly as it would on one thread (zstd's output doesn't depend on which thread or in
// what order), and the caller writes them in its own fixed order afterwards, so a seed is byte for byte the same
// whatever the number of threads.
//
// What may be shared between the threads: the zstd Context (its dictionaries are only read once `prepare` has built
// the compression dictionaries; each compression makes its own zstd context), the file cache (it has a lock), and the
// allocator, which must be thread-safe (`mem`, the heap, is; `tmem` and arenas are not).
module goggles::generator::compressor;
import goggles::core::threads, goggles::formats::zstd, goggles::generator::filecache;
import std::thread, std::atomic::types, std::sort;

<*
 One file to compress. Make it with `.data` and `.dictionary` (zstd::NO_DICTIONARY: none) and leave the rest zeroed:
 once it's done, `output` (allocated with the allocator given to `run`) or `failure` is set. Zig: Job, where `out` and
 `failure` were optionals; here "not set" is a null `output.ptr` and a null `failure`.
*>
struct Job
{
	char[] data;
	String dictionary;
	char[] output;
	fault failure;
}

<* True once the job's file was compressed (`output` holds it). *>
fn bool Job.succeeded(&self) => self.output.ptr != null;

<* The work shared by the threads of one `run`. Zig: Compressor. *>
struct Compressor
{
	<* thread-safe: the outputs are allocated from the worker threads *>
	Allocator allocator;
	zstd::Context* zs;
	<* null: no cache *>
	FileCache* cache;
	Job[] jobs;
	<* the jobs' indices, largest file first: the order they are taken in *>
	usz[] order;
	<* the place in `order` of the next job no thread has taken yet *>
	Atomic{usz} next_place;
}

<*
 Compresses every job (through `cache` when it isn't null). Uses about 75% of the CPU cores
 (threads::target_thread_count, AGENTS.md), never more threads than jobs; with one thread, or if no thread can be
 started, all of it runs on this one. Each working thread holds a level-16 zstd context (a few dozen MB).
 Fails (before compressing anything) only when a job names a dictionary the Context doesn't have, or zstd can't build
 one; a single file's failure is put in its job instead. Zig: Compressor.run.

 This thread works too, so it must have scratch memory (`tmem`) when a cache is given, as any thread calling into
 filecache must; the threads started here set up their own.
*>
fn void? run(Allocator allocator, zstd::Context* zs, FileCache* cache, Job[] jobs)
{
	return run_on_threads(allocator, zs, cache, jobs, threads::target_thread_count());
}

<*
 `run` with at most `thread_count` threads (this one counted) instead of threads::target_thread_count(); 0 counts as
 1. Kept apart so the tests can check that one thread and several give the same bytes. (Not in Zig, which always used
 targetThreadCount.)
*>
fn void? run_on_threads(Allocator allocator, zstd::Context* zs, FileCache* cache, Job[] jobs, usz thread_count)
{
	// why: a compression dictionary is built on first use, which two threads must not do at the same time
	foreach (job : jobs) zs.prepare(job.dictionary)!;

	usz[] order = alloc::alloc_array(allocator, usz, jobs.len);
	defer alloc::free(allocator, order.ptr);
	foreach (usz index, &place : order) *place = index;
	if (order.len > 1) sort::quicksort(order, &larger_file_first, jobs);

	Compressor compressor = { .allocator = allocator, .zs = zs, .cache = cache, .jobs = jobs, .order = order };
	usz wanted_thread_count = min(thread_count, (usz)jobs.len);

	// this thread works too, so one fewer is started
	usz extra_thread_count = wanted_thread_count > 0 ? wanted_thread_count - 1 : 0;
	Thread[] worker_threads = alloc::alloc_array(allocator, Thread, (sz)extra_thread_count);
	defer alloc::free(allocator, worker_threads.ptr);
	usz started_count = 0;
	while (started_count < extra_thread_count)
	{
		// a thread the system won't start is left out: the threads already running (and this one) do its share
		if (catch worker_threads[started_count].create(&work_on_worker_thread, &compressor)) break;
		started_count++;
	}
	compressor.work();
	foreach (worker_thread : worker_threads[:started_count]) (void)worker_thread.join();
}

<*
 Larger files first; equal sizes in job order, so the order never depends on the sort (a total order: any sorting
 algorithm gives the same result, here quicksort where Zig used its block sort). Zig: largerFirst.
*>
fn int larger_file_first(usz first, usz second, Job[] jobs) @local
{
	usz first_length = jobs[first].data.len;
	usz second_length = jobs[second].data.len;
	if (first_length != second_length) return first_length > second_length ? -1 : 1;
	if (first == second) return 0;
	return first < second ? -1 : 1;
}

<* A started thread's body. *>
fn int work_on_worker_thread(void* argument) @local
{
	Compressor* compressor = argument;
	// why: C3 makes scratch memory (tmem, which the cache's fs calls use) only on the main thread
	@pool_init(mem, 64 * 1024)
	{
		compressor.work();
	};
	return 0;
}

<* Takes the next job no thread has taken, until none is left. Zig: work. *>
fn void Compressor.work(&self)
{
	zstd::ReusableCompression reusable;
	defer reusable.free();
	while (true)
	{
		// relaxed (Zig's .monotonic): only the counter itself is shared through it (each job is written by one
		// thread, and the caller reads the jobs after joining the threads)
		usz place = self.next_place.add(1, RELAXED);
		if (place >= self.order.len) return;
		Job* job = &self.jobs[self.order[place]];
		char[]? compressed = self.cache
			? self.cache.compress(self.allocator, self.zs, job.data, job.dictionary, &reusable)
			: self.zs.compress_reusing(self.allocator, job.data, job.dictionary, &reusable);
		if (catch failure = compressed)
		{
			job.failure = failure;
			continue;
		}
		job.output = compressed;
	}
}
