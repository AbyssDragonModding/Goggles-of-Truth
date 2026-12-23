<*
 What directions can a dock be split in (egui_dock/src/widgets/dock_area/allowed_splits.rs).
*>
module egui_dock;

<*
 What directions can this dock be split in?

 The zero value is `ALL` (Rust: `#[default] All`). Each variant carries Rust's discriminant as `bits`.
*>
enum AllowedSplits : char (char bits)
{
	<* Allow splits in any direction (horizontal and vertical). *>
	ALL { 0b11 },
	<* Only allow split in a horizontal directions. *>
	LEFT_RIGHT_ONLY { 0b10 },
	<* Only allow splits in a vertical directions. *>
	TOP_BOTTOM_ONLY { 0b01 },
	<* Don't allow splits at all. *>
	NONE { 0b00 },
}

<* The splits allowed by both (Rust: `impl BitAnd for AllowedSplits`). *>
fn AllowedSplits AllowedSplits.bitand(self, AllowedSplits rhs) @operator(&)
	=> allowed_splits::from_u8(self.bits & rhs.bits);

module egui_dock::allowed_splits;
import egui_dock;

<* `AllowedSplits::default()`: `ALL`. *>
fn AllowedSplits default_() => ALL;

<*
 Create allowed splits from a u8, panics if an invalid value is given (Rust: private `from_u8`).

 @require bits <= 0b11 : "Provided an invalid value for allowed splits"
*>
fn AllowedSplits from_u8(char bits) @inline
{
	switch (bits)
	{
		case 0b11: return ALL;
		case 0b10: return LEFT_RIGHT_ONLY;
		case 0b01: return TOP_BOTTOM_ONLY;
		default: return NONE;
	}
}
