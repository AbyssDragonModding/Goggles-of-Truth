<*
 Lock wrappers with simple deadlock detection (Rust: `epaint::mutex`), as the generic module `epaint::mutex {Type}`:
 `Mutex{int} m = mutex::new{int}(0); int* v = m.lock(); ... m.unlock();` or `m.@lock(; int* v) { ... };`.
 Rust's lock guards unlock when dropped; in C3 call `unlock()` (or `read_unlock()` / `write_unlock()`), or use the
 `@lock` / `@read` / `@write` macros which unlock at the end of the body.
 If a lock can't be acquired within 10 seconds, a deadlock is assumed and the program panics (Rust: debug builds only).
 Locks must not be moved after they are first locked. Release the OS resources with `destroy()`.
*>
module epaint::mutex <Type>;
import std::thread, std::time;

<* After this many milliseconds waiting for a lock, a deadlock is assumed (Rust: `DEADLOCK_DURATION`, 10 s). *>
const long DEADLOCK_MS = 10_000;

<*
 Provides interior mutability (Rust: `epaint::mutex::Mutex<T>`).

 It's tailored for internal use in egui and should only be used for short locks (as a guideline,
 locks should never be held longer than a single frame). When a lock can't
 be acquired within 10 seconds, we assume a deadlock and panic (Rust: in debug builds).

 This is a thin wrapper around `std::thread::TimedMutex` (Rust: `parking_lot::Mutex`).
 Non-recursive: locking twice on the same thread deadlocks (and panics after 10 s).
*>
struct Mutex
{
	TimedMutex native;
	Type value;
}

<* A mutex holding `val` (Rust: `Mutex::new`). *>
fn Mutex new(Type val)
{
	Mutex m = { .value = val };
	m.native.init()!!;
	return m;
}

<*
 Try to acquire the lock and return the protected value; call `unlock()` when done
 (Rust: `Mutex::lock`, returning a `MutexGuard`).

 Panics if the lock can't be acquired within 10 seconds.
*>
fn Type* Mutex.lock(&self)
{
	if (catch self.native.lock_timeout(DEADLOCK_MS))
	{
		abort("DEBUG PANIC: Failed to acquire Mutex after %ds. Deadlock?", DEADLOCK_MS / 1000);
	}
	return &self.value;
}

<* Release the lock taken by `lock()` (Rust: dropping the `MutexGuard`). *>
fn void Mutex.unlock(&self) => self.native.unlock();

<* Run `body` with the lock held, then unlock. *>
macro void Mutex.@lock(&self; @body(Type* value))
{
	Type* v = self.lock();
	defer self.unlock();
	@body(v);
}

<* A new mutex holding a copy of the value, taken under the lock (Rust: `Clone`). *>
fn Mutex Mutex.clone(&self)
{
	Type v = *self.lock();
	self.unlock();
	return new(v);
}

<* Release the OS mutex. *>
fn void Mutex.destroy(&self) => self.native.destroy();

<*
 Provides interior mutability with shared reads and exclusive writes (Rust: `epaint::mutex::RwLock<T>`).

 It's tailored for internal use in egui and should only be used for short locks (as a guideline,
 locks should never be held longer than a single frame). When a lock can't
 be acquired within 10 seconds, we assume a deadlock and panic (Rust: in debug builds, wrapping `parking_lot::RwLock`).

 Reads are reentrant; a write while the same thread holds a read or write lock deadlocks (and panics after 10 s).
 Create with `rw_lock::new{Type}(val)`.
*>
struct RwLock
{
	thread::Mutex native;
	ConditionVariable cond;
	int readers;
	bool writer;
	Type value;
}

<* Wait on the condition variable, panicking after the deadlock timeout. Holds `native`. *>
fn void RwLock.wait(&self, String what)
{
	if (catch self.cond.wait_timeout(&self.native, DEADLOCK_MS))
	{
		self.native.unlock();
		abort("DEBUG PANIC: Failed to acquire RwLock %s after %ds. Deadlock?", what, DEADLOCK_MS / 1000);
	}
}

<*
 Try to acquire read-access to the lock and return the protected value; call `read_unlock()` when done
 (Rust: `RwLock::read`, returning a `RwLockReadGuard`).

 Panics if the lock can't be acquired within 10 seconds.
*>
fn Type* RwLock.read(&self)
{
	self.native.lock();
	while (self.writer) self.wait("read");
	self.readers++;
	self.native.unlock();
	return &self.value;
}

<* Release a read lock (Rust: dropping the `RwLockReadGuard`). *>
fn void RwLock.read_unlock(&self)
{
	self.native.lock();
	if (--self.readers == 0) self.cond.broadcast();
	self.native.unlock();
}

<*
 Try to acquire write-access to the lock and return the protected value; call `write_unlock()` when done
 (Rust: `RwLock::write`, returning a `RwLockWriteGuard`).

 Panics if the lock can't be acquired within 10 seconds.
*>
fn Type* RwLock.write(&self)
{
	self.native.lock();
	while (self.writer || self.readers > 0) self.wait("write");
	self.writer = true;
	self.native.unlock();
	return &self.value;
}

<* Release the write lock (Rust: dropping the `RwLockWriteGuard`). *>
fn void RwLock.write_unlock(&self)
{
	self.native.lock();
	self.writer = false;
	self.cond.broadcast();
	self.native.unlock();
}

<* Run `body` with read-access, then unlock. *>
macro void RwLock.@read(&self; @body(Type* value))
{
	Type* v = self.read();
	defer self.read_unlock();
	@body(v);
}

<* Run `body` with write-access, then unlock. *>
macro void RwLock.@write(&self; @body(Type* value))
{
	Type* v = self.write();
	defer self.write_unlock();
	@body(v);
}

<* Release the OS resources. *>
fn void RwLock.destroy(&self)
{
	self.cond.destroy();
	self.native.destroy();
}

<* Constructors of `RwLock` (Rust: `RwLock::new`). *>
module epaint::rw_lock <Type>;
import epaint::mutex, std::thread;

<* A read-write lock holding `val` (Rust: `RwLock::new`). *>
fn RwLock{Type} new(Type val)
{
	RwLock{Type} l = { .value = val };
	l.native.init()!!;
	l.cond.init()!!;
	return l;
}
