<*
 The rest of the class module (egui/src/class/**): `ClassName` and `Classes` themselves live in widget_style.c3
 (owned by the widgets port); this file adds the iteration/builder helpers, the `HasClasses` interface and `ROOT`.
*>
module egui;
import emath, ecolor, epaint, std::collections::list, std::collections::map, std::math @norecurse, std::io;

<* The classes, in order, to iterate over. Rust: `Classes::iter`. *>
fn ClassName[] Classes.iter(&self) => self.as_slice();

<*
 Append all classes of `other` at the end, deduplicating them. A class that is already present is moved to the end,
 since order can matter. Rust: `Classes::extend` / `HasClasses::add_classes`.
*>
fn void Classes.extend(&self, Classes other)
{
	foreach (c : other.as_slice()) self.add_class(c);
}

<* With a class added (builder style). Rust: `HasClasses::with_class`. *>
fn Classes Classes.with_class(self, ClassName class)
{
	self.add_class(class);
	return self;
}

<* With classes appended, deduplicated (builder style). Rust: `HasClasses::with_classes`. *>
fn Classes Classes.with_classes(self, Classes classes)
{
	self.extend(classes);
	return self;
}

<* Space separated class names. Rust: `impl Display for Classes`. *>
fn sz? Classes.to_format(&self, Formatter* f) @dynamic
{
	sz n;
	foreach (i, c : self.as_slice()) n += f.printf(i ? " %s" : "%s", c)!;
	return n;
}

<*
 Anything with classes (widgets, containers). Any widgets supporting `Classes` must implement this interface.
 Rust: `egui::class::HasClasses`; its provided methods (`has_class`, `add_class`, ...) are called on the returned
 `Classes`.
*>
interface HasClasses
{
	<* The classes, to read or change. Rust: `HasClasses::classes_mut`. *>
	fn Classes* classes_mut();
}

<* Constructors of `ClassName` (Rust: `ClassName::...`). *>
module egui::class_name;
import emath, ecolor, epaint, std::collections::list, std::collections::map, std::math @norecurse, std::io, egui;

<* A class from a string known at compile time. This never allocates. Rust: `ClassName::from_static`. *>
fn ClassName from_static(String class) => class;
<* A class name from a string (borrowed). Rust: `ClassName::new`. *>
fn ClassName new(String class) => class;

<* Constants of the class module. *>
module egui::class;
import emath, ecolor, epaint, std::collections::list, std::collections::map, std::math @norecurse, std::io, egui;

<* Present on every top-level Ui. Rust: `egui::class::ROOT`. *>
const ClassName ROOT = "egui::root";
