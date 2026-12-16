// goggles::platform::sha256_hardware on every processor but x86-64: the standard library's SHA-256.
// (sha256_hardware_x86_64.c3 uses the x86-64 SHA instructions when the processor has them.)
module goggles::platform::sha256_hardware @feat(!X86_64);
import std::hash::sha256;

<* False: no hardware SHA-256 here. *>
fn bool can_use_sha_instructions() => false;

<* SHA-256 of `data`. *>
fn char[32] sha256_digest(char[] data) => sha256::hash(data);

<* SHA-256 fed in parts (init, update as often as needed, final): the standard library's hasher. *>
struct Sha256Hasher
{
	Sha256 inner;
}

fn void Sha256Hasher.init(&self) => self.inner.init();
fn void Sha256Hasher.update(&self, char[] data) => self.inner.update(data);
fn char[32] Sha256Hasher.final(&self) => self.inner.final();
