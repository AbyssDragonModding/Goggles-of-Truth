<*
 Axis and overlay placement (egui_plot/src/placement.rs).
*>
module egui_plot;

<* Placement of the horizontal X-axis. Rust: `VPlacement`. *>
enum VPlacement : char
{
	TOP,     // above the plot
	BOTTOM,  // below the plot
}

<* Placement of the vertical Y-axis. Rust: `HPlacement`. *>
enum HPlacement : char
{
	LEFT,   // left of the plot
	RIGHT,  // right of the plot
}

<* Placement of an axis. Rust: `Placement`. *>
enum Placement : char
{
	LEFT_BOTTOM,  // bottom for the x-axis, left for the y-axis
	RIGHT_TOP,    // top for the x-axis, right for the y-axis
}

<* Rust: `impl From<HPlacement> for Placement`. *>
fn Placement HPlacement.to_placement(self) => self == LEFT ? LEFT_BOTTOM : RIGHT_TOP;
<* Rust: `impl From<VPlacement> for Placement`. *>
fn Placement VPlacement.to_placement(self) => self == BOTTOM ? LEFT_BOTTOM : RIGHT_TOP;
<* Rust: `impl From<Placement> for HPlacement`. *>
fn HPlacement Placement.to_hplacement(self) => self == LEFT_BOTTOM ? HPlacement.LEFT : HPlacement.RIGHT;
<* Rust: `impl From<Placement> for VPlacement`. *>
fn VPlacement Placement.to_vplacement(self) => self == LEFT_BOTTOM ? VPlacement.BOTTOM : VPlacement.TOP;

<* Where to place the plot legend or the coordinates. Rust: `Corner`. *>
enum Corner : char
{
	LEFT_TOP,
	RIGHT_TOP,
	LEFT_BOTTOM,
	RIGHT_BOTTOM,
}

<* Constructors of `Corner` (Rust: `Corner::...`). *>
module egui_plot::corner;
import egui_plot;

Corner[*] all_corners @private = { LEFT_TOP, RIGHT_TOP, LEFT_BOTTOM, RIGHT_BOTTOM };

<* All corners. Rust: `Corner::all`. *>
fn Corner[] all() => all_corners[..];
