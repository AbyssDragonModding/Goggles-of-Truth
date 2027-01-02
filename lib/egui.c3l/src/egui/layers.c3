<*
 Handles paint layers, i.e. how things are sometimes painted behind or in front of other things:
 the shapes painted on each layer during a pass (egui/src/layers.rs). `LayerId` and `Order` are in id.c3.
*>
module egui;
import emath, ecolor, epaint, std::collections::list, std::collections::map, std::math @norecurse, std::io;

<* A unique identifier of a specific `Shape` in a `PaintList`: its index. Rust: `egui::layers::ShapeIdx`. *>
typedef ShapeIdx = sz;

<* A list of shapes, painted in order, on one layer. Rust: `egui::layers::PaintList`. *>
struct PaintList
{
	ClippedShapeList list; // the shapes (allocated with the pass allocator)
}

<* Rust: `PaintList::is_empty`. *>
fn bool PaintList.is_empty(&self) => self.list.is_empty();

<* The index the next added shape will get. Rust: `PaintList::next_idx`. *>
fn ShapeIdx PaintList.next_idx(&self) => (ShapeIdx)self.list.len();

<* Add a shape; returns its index. Rust: `PaintList::add`. *>
fn ShapeIdx PaintList.add(&self, Rect clip_rect, Shape shape)
{
	ShapeIdx idx = self.next_idx();
	self.list.push(clipped_shape::new(clip_rect, shape));
	return idx;
}

<* Add several shapes with the same clip rect. Rust: `PaintList::extend`. *>
fn void PaintList.extend(&self, Rect clip_rect, Shape[] shapes)
{
	foreach (s : shapes) self.list.push(clipped_shape::new(clip_rect, s));
}

<*
 Modify an existing `Shape`: replace the shape at `idx`. An index out of bounds is ignored. Rust: `PaintList::set`.

 Sometimes you want to paint a frame behind some contents, but don't know how large the frame needs to be
 until the contents have been added, and therefore also painted to the `PaintList`.

 The solution is to allocate a `Shape` using `idx = paint_list.add(cr, shape::NOOP)`
 and then later setting it using `paint_list.set(idx, cr, frame)`.
*>
fn void PaintList.set(&self, ShapeIdx idx, Rect clip_rect, Shape shape)
{
	if ((sz)idx >= self.list.len()) return;
	self.list[(sz)idx] = clipped_shape::new(clip_rect, shape);
}

<*
 Set the shape at `idx` to be empty (a no-op shape). Rust: `PaintList::reset_shape`.
 @require (sz)idx < self.list.len() : "index out of bounds"
*>
fn void PaintList.reset_shape(&self, ShapeIdx idx) => self.list[(sz)idx].shape = shape::NOOP;

<* Call `f` on the shape at `idx`, if there is one. Rust: `PaintList::mutate_shape`. *>
fn void PaintList.mutate_shape(&self, ShapeIdx idx, ClippedShapeFn f, void* user = null)
{
	if ((sz)idx < self.list.len()) f(&self.list[(sz)idx], user);
}

<* Transform (move/scale) all shapes in-place. Rust: `PaintList::transform`. *>
fn void PaintList.transform(&self, TSTransform transform) => self.transform_range((ShapeIdx)0, self.next_idx(), transform);

<*
 Transform the shapes in `[start, end)` in-place. Rust: `PaintList::transform_range`.
 @require start <= end && (sz)end <= self.list.len()
*>
fn void PaintList.transform_range(&self, ShapeIdx start, ShapeIdx end, TSTransform transform)
{
	for (sz i = (sz)start; i < (sz)end; i++) self.list[i].transform(transform);
}

<*
 Transform each `Shape` and clip rectangle by this much, in-place, but only after the
 shapes have been tessellated and snapped to the pixel grid. Rust: `PaintList::transform_after_rounding`.

 See `ClippedShape.transform_after_tessellation` for which of the two you want.
*>
fn void PaintList.transform_after_rounding(&self, TSTransform transform)
	=> self.transform_after_rounding_range((ShapeIdx)0, self.next_idx(), transform);

<*
 Transform the shapes in `[start, end)` after their tessellation. Rust: `PaintList::transform_after_rounding_range`.
 @require start <= end && (sz)end <= self.list.len()
*>
fn void PaintList.transform_after_rounding_range(&self, ShapeIdx start, ShapeIdx end, TSTransform transform)
{
	for (sz i = (sz)start; i < (sz)end; i++)
	{
		ClippedShape* cs = &self.list[i];
		cs.clip_rect = transform.mul_rect(cs.clip_rect);
		cs.transform_after_tessellation = transform * cs.effective_transform();
	}
}

<* All shapes, in paint order. Rust: `PaintList::all_entries`. *>
fn ClippedShape[] PaintList.all_entries(&self) => self.list.array_view();

<* Called with a shape of a `PaintList` (Rust: `FnOnce(&mut ClippedShape)`). *>
alias ClippedShapeFn = fn void(ClippedShape* shape, void* user);

<* The shapes of one layer. *>
struct LayerShapes
{
	LayerId layer; // the layer
	PaintList shapes; // in paint order
}

<* This is where painted `Shape`s end up during a frame, per layer. Rust: `egui::layers::GraphicLayers`. *>
struct GraphicLayers
{
	List{LayerShapes} layers; // in creation order
	Allocator allocator; // of the pass
}

<* Start a pass: the lists are allocated with `allocator` (the pass allocator). *>
fn void GraphicLayers.init(&self, Allocator allocator)
{
	*self = { .allocator = allocator };
	self.layers.init(allocator);
}

<* The shape list of `layer_id`, created on first use. Rust: `GraphicLayers::entry`. *>
fn PaintList* GraphicLayers.entry(&self, LayerId layer_id)
{
	if (try p = self.get_mut(layer_id)) return p;
	LayerShapes ls = { .layer = layer_id };
	ls.shapes.list.init(self.allocator);
	self.layers.push(ls);
	return &self.layers[self.layers.len() - 1].shapes;
}

<* The shape list of `layer_id`, if anything was painted on it. Rust: `GraphicLayers::get`. *>
fn PaintList*? GraphicLayers.get(&self, LayerId layer_id) => self.get_mut(layer_id);

<* The shape list of `layer_id`, to change. Rust: `GraphicLayers::get_mut`. *>
fn PaintList*? GraphicLayers.get_mut(&self, LayerId layer_id)
{
	foreach (&ls : self.layers) if (ls.layer.eq(layer_id)) return &ls.shapes;
	return NOT_FOUND~;
}

<* The layers that have shapes, by order. Rust: `GraphicLayers::painted_layer_ids`. *>
fn LayerId[] GraphicLayers.painted_layer_ids(&self, Allocator allocator = tmem)
{
	List{LayerId} ids;
	ids.init(allocator);
	foreach (Order order : Order::values)
	{
		foreach (&ls : self.layers) if (ls.layer.order == order && !ls.shapes.is_empty()) ids.push(ls.layer);
	}
	return ids.array_view();
}

<*
 All shapes in paint order, emptying the lists: per `Order`, the layers in the z-order of `areas` and then the
 layers `areas` does not know (e.g. panels; before the others here, in creation order). Rust: `GraphicLayers::drain`
 (the `to_global` transforms are applied by `Context.end_pass` before).
*>
fn ClippedShapeList GraphicLayers.drain(&self, Allocator allocator, Areas* areas)
{
	ClippedShapeList all;
	all.init(allocator);
	foreach (Order order : Order::values)
	{
		foreach (&ls : self.layers)
		{
			if (ls.layer.order == order && !@ok(areas.order_index(ls.layer))) all.add_all(&ls.shapes.list);
		}
		foreach (layer : areas.order)
		{
			if (layer.order != order) continue;
			foreach (&ls : self.layers) if (ls.layer.eq(layer)) all.add_all(&ls.shapes.list);
		}
	}
	foreach (&ls : self.layers) ls.shapes.list.clear();
	return all;
}

<* Read-only access to `GraphicLayers`, where painted `Shape`s are written to. Rust: `Context::graphics`. *>
fn void Context.graphics(&self, GraphicLayersFn reader, void* user = null) => reader(&self.graphics_, user);
<* Read-write access to `GraphicLayers`, where painted `Shape`s are written to. Rust: `Context::graphics_mut`. *>
fn void Context.graphics_mut(&self, GraphicLayersFn writer, void* user = null) => writer(&self.graphics_, user);

<* Called with the `GraphicLayers` of the pass. *>
alias GraphicLayersFn = fn void(GraphicLayers* layers, void* user);
