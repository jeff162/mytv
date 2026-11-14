{{flutter_js}}
{{flutter_build_config}}

// Flutter's own service worker is deprecated and only unregisters itself,
// which would remove ours (sw.js, registered by index.html), so it is not
// requested here.
_flutter.loader.load();
