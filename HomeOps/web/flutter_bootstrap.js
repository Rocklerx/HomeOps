{{flutter_js}}
{{flutter_build_config}}

// HomeOps Web (1.7.0): the "Loading HomeOps" screen of index.html stays
// until the app runs. No service worker: the website always comes fresh
// from the HomeOps core (it answers unchanged files with 304).
_flutter.loader.load({
  onEntrypointLoaded: async function (engineInitializer) {
    const appRunner = await engineInitializer.initializeEngine();
    await appRunner.runApp();
    const splash = document.getElementById('homeops-splash');
    if (splash) splash.remove();
  },
});
