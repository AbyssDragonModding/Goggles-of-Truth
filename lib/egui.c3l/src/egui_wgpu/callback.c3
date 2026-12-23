<*
 Custom wgpu painting inside egui (Rust egui-wgpu renderer.rs: CallbackTrait, Callback,
 CallbackResources).

 ```
 struct Triangle (CallbackTrait) { float angle; }
 fn void Triangle.paint(&self, PaintCallbackInfo info, webgpu::RenderPassEncoder pass, CallbackResources* res) @dynamic
 {
     MyPipeline* p = res.get(MyPipeline)!!;
     pass.setPipeline(p.pipeline);
     pass.draw(3, 1, 0, 0);
 }
 // in the UI:
 ui.painter().add(callback::new_paint_callback(rect, alloc::new(tmem, Triangle, { angle })));
 ```
*>
module egui_wgpu @feat(EGUI_WGPU);
import webgpu, emath, epaint, std::collections::list @norecurse;

<* A list of command buffers, e.g. those CallbackTrait.prepare gives to the renderer. *>
alias CommandBufferList = List{webgpu::CommandBuffer};

<*
 You can use this for storage when implementing CallbackTrait: resources shared by all CallbackTrait calls
 (egui_wgpu::CallbackResources, a type map): at most one value per type. Values are copied into memory from the
 allocator given to `init` (the Renderer's); ones with GPU objects should be released by the user before
 clear()/free() (free does not release anything inside them).
*>
struct CallbackResources
{
	<* Allocates the values and the list (set by `init`). *>
	Allocator allocator;
	List{any} values;
}

<* Start an empty map whose values are allocated with `allocator`. Free with `free`. *>
fn void CallbackResources.init(&self, Allocator allocator = mem)
{
	*self = { .allocator = allocator };
	self.values.init(allocator);
}

<* The stored value of type $Type, or null. *>
macro CallbackResources.get_ptr(&self, $Type)
{
	foreach (v : self.values) if (v.type == $Type::typeid) return ($Type*)v.ptr;
	return null;
}

<*
 The stored value of type $Type (TypeMap::get / get_mut).
 @return? NOT_FOUND
*>
macro CallbackResources.get(&self, $Type)
{
	$Type* p = self.get_ptr($Type);
	if (!p) return NOT_FOUND~;
	return p;
}

<* True if a value of type $Type is stored (TypeMap::contains). *>
macro bool CallbackResources.contains(&self, $Type) => self.get_ptr($Type) != null;

<* Store `value`, replacing a stored value of the same type (TypeMap::insert). Returns the stored copy. *>
macro CallbackResources.insert(&self, value)
{
	var $Type = $Typeof(value);
	$Type* p = self.get_ptr($Type);
	if (p)
	{
		*p = value;
		return p;
	}
	if (!self.values.is_initialized()) self.init();   // a zero map (no `init`): the heap
	p = alloc::new(self.allocator, $Type, value);
	self.values.push(p);
	return p;
}

<* Remove (and free) the stored value of type $Type; true if there was one (TypeMap::remove). *>
macro bool CallbackResources.remove(&self, $Type)
{
	foreach (i, v : self.values)
	{
		if (v.type == $Type::typeid)
		{
			alloc::free(self.allocator, v.ptr);
			self.values.remove_at(i);
			return true;
		}
	}
	return false;
}

<* Number of stored values (TypeMap::len). *>
fn sz CallbackResources.len(&self) => self.values.len();

<* Remove (and free) every value (TypeMap::clear). *>
fn void CallbackResources.clear(&self)
{
	foreach (v : self.values) alloc::free(self.allocator, v.ptr);
	self.values.clear();
}

<* Free the values and the map. *>
fn void CallbackResources.free(&self)
{
	self.clear();
	self.values.free();
}

<*
 A callback interface that can be used to compose an epaint::PaintCallback via Callback for custom wgpu
 rendering (egui_wgpu::CallbackTrait).

 Callbacks in a Renderer are done in three steps:
 * `prepare`: called for all registered callbacks before the main egui render pass.
 * `finish_prepare`: called for all registered callbacks after all callbacks finished calling prepare.
 * `paint`: called for all registered callbacks during the main egui render pass, with the pass's viewport
   set to the callback rect.

 Each callback has access to the CallbackResources stored in the Renderer (`Renderer.callback_resources`).
 This can be used to store wgpu resources that need to be accessed during the `paint` step.

 Command submission: the passed-in command encoder is egui's and can be used directly to record wgpu
 commands for simple use cases; this allows reusing the same encoder for all callbacks and egui rendering
 itself. For more complicated use cases, `prepare`/`finish_prepare` can also push arbitrary command buffers
 onto `out` and have complete control over how they get created and fed. In particular, this gives an
 opportunity to parallelize command registration and prevents a faulty callback from poisoning the main
 wgpu pipeline. With egui_wgpu's Painter (and eframe), they are submitted before egui's own command buffer,
 all at once in a single submit call. Those from
 `finish_prepare` are always issued after those from `prepare`, and the order within the ones from
 `prepare` follows the order the respective callback shapes were submitted in.

 See egui's `custom3d_wgpu` demo for a detailed usage example.
*>
interface CallbackTrait
{
	<* Called before the main egui render pass (default: nothing). *>
	fn void prepare(webgpu::Device device, webgpu::Queue queue, ScreenDescriptor* screen_descriptor, webgpu::CommandEncoder egui_encoder,
	                CallbackResources* callback_resources, CommandBufferList* out) @optional;
	<* Called after all `prepare` calls are done (default: nothing). *>
	fn void finish_prepare(webgpu::Device device, webgpu::Queue queue, webgpu::CommandEncoder egui_encoder,
	                       CallbackResources* callback_resources, CommandBufferList* out) @optional;
	<*
	 Called after all `finish_prepare` calls are done. It is given access to the render pass so that it can
	 issue draw commands into the same render pass that is used for all other egui elements.
	*>
	fn void paint(PaintCallbackInfo info, webgpu::RenderPassEncoder render_pass, CallbackResources* callback_resources);
}

<*
 You can use this to do custom wgpu rendering in an egui app (egui_wgpu::Callback): a CallbackTrait wrapped
 for epaint::PaintCallback. Implement CallbackTrait and call callback::new_paint_callback. This can be turned
 into an epaint::PaintCallback and epaint::Shape.
*>
struct Callback
{
	CallbackTrait callback;
}

<* Constructors of `Callback` (Rust: `Callback::new_paint_callback`). *>
module egui_wgpu::callback @feat(EGUI_WGPU);
import emath, epaint, egui_wgpu;

<*
 Creates a new epaint::PaintCallback from a callback interface instance, which the egui_wgpu Renderer runs
 (Callback::new_paint_callback); add it with
 `painter.add(...)` or `shape::from(...)`. The Callback wrapper is allocated with `allocator`
 (default: the temp allocator, which lives for the frame); `callback` must live as long.
*>
fn PaintCallback new_paint_callback(Rect rect, CallbackTrait callback, Allocator allocator = tmem)
	=> { rect, alloc::new(allocator, Callback, { callback }) };
