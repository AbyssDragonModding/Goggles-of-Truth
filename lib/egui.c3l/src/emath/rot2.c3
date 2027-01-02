<* 2D rotation and uniform scale (Rust: `emath::Rot2`). *>
module emath;
import std::math @norecurse, std::io;

<*
 Represents a rotation in the 2D plane (Rust: `Rot2`).

 A rotation of TAU/4 = 90° rotates the X axis to the Y axis.

 Normally a `Rot2` is normalized (unit-length). If not, it will also scale vectors.

 `{ s, c }` = (sin, cos) of the angle times the scale (private fields in Rust). Compose with `*`: `rot * vec`,
 `rot * rot`, `rot * 2.0f`, `2.0f * rot`, `rot / 2.0f`. Default / identity: `rot2::IDENTITY`.
*>
struct Rot2
{
	<* `sin(angle)`, times the scale. *>
	float s;
	<* `cos(angle)`, times the scale. *>
	float c;
}

<* The angle in radians (Rust: `Rot2::angle`). *>
fn float Rot2.angle(self) => math::atan2(self.s, self.c);
<* The factor by which vectors will be scaled (Rust: `Rot2::length`). *>
fn float Rot2.length(self) => math::sqrt(self.c * self.c + self.s * self.s);
<* The scale factor squared (Rust: `Rot2::length_squared`). *>
fn float Rot2.length_squared(self) => self.c * self.c + self.s * self.s;
<* True if both components are finite (Rust: `Rot2::is_finite`). *>
fn bool Rot2.is_finite(self) => math::is_finite(self.c) && math::is_finite(self.s);
<* The rotation (and scale) that undoes this one (Rust: `Rot2::inverse`). *>
fn Rot2 Rot2.inverse(self) => (Rot2){ -self.s, self.c } / self.length_squared();
<* The same rotation with scale 1 (Rust: `Rot2::normalized`). *>
fn Rot2 Rot2.normalized(self)
{
	float l = self.length();
	return { self.s / l, self.c / l };
}
<* Compose two rotations: `self * r` (Rust: `Mul<Rot2> for Rot2`). *>
fn Rot2 Rot2.mul(self, Rot2 r) @operator(*) => { self.s * r.c + self.c * r.s, self.c * r.c - self.s * r.s };
<* Rotates (and maybe scales) the vector: `rot * v` (Rust: `Mul<Vec2> for Rot2`). *>
fn Vec2 Rot2.mul_vec2(self, Vec2 v) @operator(*) => { self.c * v.x - self.s * v.y, self.s * v.x + self.c * v.y };
<* Scales the rotor: `rot * f` and `f * rot` (Rust: `Mul<f32> for Rot2`, `Mul<Rot2> for f32`). *>
fn Rot2 Rot2.mul_f32(self, float f) @operator_s(*) => { self.s * f, self.c * f };
<* Scales the rotor: `rot / f` (Rust: `Div<f32> for Rot2`). *>
fn Rot2 Rot2.div_f32(self, float f) @operator(/) => { self.s / f, self.c / f };
<* Formats as `Rot2 { angle: 45.0°, length: 1 }` (Rust: `Debug`). *>
fn sz? Rot2.to_format(&self, Formatter* f) @dynamic
{
	return f.printf("Rot2 { angle: %.1f°, length: %s }", self.angle() * (float)(180.0 / math::PI), self.length());
}

<* Associated items of `Rot2`. *>
module emath::rot2;
import emath, std::math @norecurse;

<* The identity rotation: nothing rotates (Rust: `Rot2::IDENTITY`, also its `Default`). *>
const Rot2 IDENTITY = { 0.0f, 1.0f };
<*
 Angle is clockwise in radians (Rust: `Rot2::from_angle`).
 A TAU/4 = 90° rotation means rotating the X axis to the Y axis.
*>
fn Rot2 from_angle(float angle) => { math::sin(angle), math::cos(angle) };
