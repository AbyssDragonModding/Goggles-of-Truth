<*
 Socket positions along a node's edges (Rust: `egui_graph::socket::layout`, src/socket/layout.rs and
 src/socket/layout/grid.rs).
*>
module egui_graph;
import emath, egui, std::collections::list;

<* An explicit socket position (Rust: an entry of the private `SocketPositions::Explicit` `BTreeMap<usize, f32>`). *>
struct SocketCross
{
	sz index;
	float cross;
}

<* The positions of one side's sockets (Rust: the private `SocketPositions`). *>
struct SocketPositions
{
	<* `false`: `count` evenly spaced sockets; `true`: the explicit positions in `explicit`, sorted by index. *>
	bool is_explicit;
	sz count;
	List{SocketCross} explicit;
}

fn void SocketPositions.set_explicit(&self, Allocator allocator, sz ix, float cross)
{
	if (!self.is_explicit)
	{
		self.is_explicit = true;
		self.explicit.init(allocator);
	}
	foreach (i, &e : self.explicit)
	{
		if (e.index == ix)
		{
			e.cross = cross;
			return;
		}
		if (e.index > ix)
		{
			self.explicit.insert_at(i, { ix, cross });
			return;
		}
	}
	self.explicit.push({ ix, cross });
}

<*
 Describes where a node's sockets sit along its edges (Rust: `SocketLayout`).

 By default the inputs and outputs are evenly spaced. The content of a node may register explicit positions instead,
 e.g. with `row` or `col`, or `input_at` / `output_at`. Explicit positions are allocated with the allocator given to
 `socket_layout::evenly_spaced` (the frame allocator inside a node), so a `SocketLayout` lives until the end of the
 pass.
*>
struct SocketLayout
{
	egui::Direction flow;
	SocketPositions inputs;
	SocketPositions outputs;
	Allocator allocator;
}

<* Place input `ix` at the given cross-axis screen coordinate (`y` for horizontal flows, `x` for vertical) (Rust: `SocketLayout::input_at`). *>
fn void SocketLayout.input_at(&self, sz ix, float cross) => self.inputs.set_explicit(self.allocator, ix, cross);

<* Place output `ix` at the given cross-axis screen coordinate (Rust: `SocketLayout::output_at`). *>
fn void SocketLayout.output_at(&self, sz ix, float cross) => self.outputs.set_explicit(self.allocator, ix, cross);

<* Place input `ix` at the cross-axis centre of `rect` (Rust: `SocketLayout::input`). *>
fn void SocketLayout.input(&self, sz ix, Rect rect) => self.input_at(ix, cross_axis_center(self.flow, rect));

<* Place output `ix` at the cross-axis centre of `rect` (Rust: `SocketLayout::output`). *>
fn void SocketLayout.output(&self, sz ix, Rect rect) => self.output_at(ix, cross_axis_center(self.flow, rect));

<* The input and output socket of a row or column, if any (Rust: `Option<usize>` arguments). *>
const sz NO_SOCKET = sz::max;

fn InnerResponse SocketLayout.aligned(&self, Ui* ui, sz input, sz output, UiFn content, void* user)
{
	InnerResponse ir = ui.scope(content, user);
	if (input != NO_SOCKET) self.input(input, ir.response.rect);
	if (output != NO_SOCKET) self.output(output, ir.response.rect);
	return ir;
}

<*
 Add a row of content within a scope, placing the input and/or output socket (pass `NO_SOCKET` for none, Rust:
 `None`) at the row's cross-axis centre (Rust: `SocketLayout::row`). Meant for horizontal flows.
*>
fn InnerResponse SocketLayout.row(&self, Ui* ui, sz input, sz output, UiFn content, void* user = null)
	=> self.aligned(ui, input, output, content, user);

<*
 Add a column of content within a scope, placing the input and/or output socket (pass `NO_SOCKET` for none, Rust:
 `None`) at the column's cross-axis centre (Rust: `SocketLayout::col`). Meant for vertical flows.
*>
fn InnerResponse SocketLayout.col(&self, Ui* ui, sz input, sz output, UiFn content, void* user = null)
	=> self.aligned(ui, input, output, content, user);

<* Resolve the layout to concrete socket positions on `rect` (Rust: `pub(crate) SocketLayout::resolve`). *>
fn NodeSockets SocketLayout.resolve(&self, egui::Direction flow, Rect rect, float socket_padding, Allocator allocator)
{
	return {
		flow,
		resolve_positions(&self.inputs, flow, rect, socket_padding, true, allocator),
		resolve_positions(&self.outputs, flow, rect, socket_padding, false, allocator),
	};
}

<* Content of a `SocketGrid` (Rust: `impl FnOnce(&mut SocketGrid<'_>, &mut egui::Ui) -> R`). *>
alias SocketGridFn = fn void(SocketGrid* grid, Ui* ui, void* user);

<*
 Helper for registering sockets aligned with rows inside a `Grid` (Rust: `SocketGrid`).

 Created by `SocketLayout.grid`. Each call to `SocketGrid.row` adds content cells to the grid and registers
 input/output sockets at the row's cross-axis center.
*>
struct SocketGrid
{
	SocketLayout* layout;
}

struct GridCall @private
{
	SocketLayout* layout;
	SocketGridFn content;
	void* user;
}

<*
 Render content inside a `Grid`, registering sockets aligned with individual rows via `SocketGrid.row` (Rust:
 `SocketLayout::grid`).

 The caller provides a pre-configured `Grid` for full control over spacing, striping, etc. Widgets placed within each
 `SocketGrid.row` closure become grid cells, and `Grid` aligns columns across rows. The returned `inner` is `user`.
*>
fn InnerResponse SocketLayout.grid(&self, Grid grid, Ui* ui, SocketGridFn content, void* user = null)
{
	GridCall call = { self, content, user };
	InnerResponse ir = grid.show(ui, fn void(Ui* ui, void* u) {
		GridCall* c = u;
		SocketGrid sg = { c.layout };
		c.content(&sg, ui, c.user);
	}, &call);
	ir.inner = user;
	return ir;
}

<*
 Add a row of content to the grid, optionally registering input and output sockets (pass `NO_SOCKET` for none, Rust:
 `None`) at the row's cross-axis center (Rust: `SocketGrid::row`).

 Widgets added by `content` become cells in the current grid row. After the content, `ui.end_row()` is called
 automatically.
*>
fn void SocketGrid.row(&self, Ui* ui, sz input, sz output, UiFn content, void* user = null)
{
	float row_top = ui.cursor().top();
	content(ui, user);
	ui.end_row();
	float next_row_top = ui.cursor().top();
	float spacing = ui.spacing().item_spacing.y;
	float cross = row_top + (next_row_top - row_top - spacing) / 2.0f;
	if (input != NO_SOCKET) self.layout.input_at(input, cross);
	if (output != NO_SOCKET) self.layout.output_at(output, cross);
}

fn float cross_axis_center(egui::Direction flow, Rect rect) @private
	=> flow == LEFT_TO_RIGHT || flow == RIGHT_TO_LEFT ? rect.center().y : rect.center().x;

fn SocketPos[] resolve_positions(SocketPositions* positions, egui::Direction flow, Rect rect, float socket_padding,
	bool is_input, Allocator allocator) @private
{
	if (!positions.is_explicit)
	{
		bool horizontal = flow == LEFT_TO_RIGHT || flow == RIGHT_TO_LEFT;
		float cross_min = horizontal ? rect.min.y : rect.min.x;
		float cross_len = horizontal ? rect.height() : rect.width();
		float[] offsets = evenly_spaced_cross_offsets(positions.count, cross_len, socket_padding, tmem);
		SocketPos[] out = alloc::new_array(allocator, SocketPos, offsets.len);
		foreach (ix, offset : offsets) out[ix] = { ix, socket_pos(flow, rect, is_input, cross_min + offset) };
		return out;
	}
	SocketPos[] out = alloc::new_array(allocator, SocketPos, positions.explicit.len());
	foreach (i, e : positions.explicit) out[i] = { e.index, socket_pos(flow, rect, is_input, e.cross) };
	return out;
}

<* The cross-axis offsets of `count` evenly spaced sockets along an edge of length `cross_len` (Rust: `pub(crate) evenly_spaced_cross_offsets`, an iterator). *>
fn float[] evenly_spaced_cross_offsets(sz count, float cross_len, float socket_padding, Allocator allocator = tmem)
{
	float gap = count > 1 ? (cross_len - socket_padding * 2.0f) / (float)(count - 1) : 0.0f;
	float[] out = alloc::new_array(allocator, float, count);
	foreach (ix, &o : out) *o = socket_padding + gap * (float)ix;
	return out;
}

<* The screen position of a socket at the cross-axis coordinate `cross` on the input or output edge of `rect` (Rust: `pub(crate) socket_pos`). *>
fn Pos2 socket_pos(egui::Direction flow, Rect rect, bool is_input, float cross)
{
	switch (flow)
	{
		case LEFT_TO_RIGHT: return { is_input ? rect.min.x : rect.max.x, cross };
		case RIGHT_TO_LEFT: return { is_input ? rect.max.x : rect.min.x, cross };
		case TOP_DOWN: return { cross, is_input ? rect.min.y : rect.max.y };
		case BOTTOM_UP: return { cross, is_input ? rect.max.y : rect.min.y };
	}
}

<* Constructors of `SocketLayout` (Rust: `impl SocketLayout`). *>
module egui_graph::socket_layout;
import egui_graph, egui;

<* `inputs` and `outputs` evenly spaced sockets on the edges given by `flow` (Rust: `SocketLayout::evenly_spaced`). *>
fn SocketLayout evenly_spaced(egui::Direction flow, sz inputs, sz outputs, Allocator allocator = tmem)
{
	return { .flow = flow, .inputs = { .count = inputs }, .outputs = { .count = outputs }, .allocator = allocator };
}
