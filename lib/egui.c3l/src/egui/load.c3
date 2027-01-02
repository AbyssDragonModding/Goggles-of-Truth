<* Helpers for image loaders (egui/src/load.rs). *>
module egui::load;

<*
 Does the path of `uri` have the file extension `extension`?

 The comparison ignores ASCII case and any `#fragment` at the end of the URI,
 so `has_extension("cat.GIF#frame=2", "gif")` is `true`. Like Rust's `Path::extension`, a file name
 without a dot, or with only a leading dot, has no extension.

 This is useful when implementing an `ImageLoader`. Rust: `egui::load::has_extension`.
*>
fn bool has_extension(String uri, String extension)
{
	String path = uri;
	if (try hash = uri.index_of_char('#')) path = uri[:hash];
	String file_name = path;
	if (try slash = path.rindex_of_char('/')) file_name = path[slash + 1..];
	sz? dot = file_name.rindex_of_char('.');
	if (catch dot) return false;
	if (dot == 0) return false; // e.g. ".svg" is a file name without extension
	String found = file_name[dot + 1..];
	if (found.len != extension.len) return false;
	foreach (i, c : found)
	{
		if (c.to_lower() != extension[i].to_lower()) return false;
	}
	return true;
}
