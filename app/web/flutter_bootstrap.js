{{flutter_js}}
{{flutter_build_config}}

// Use same-origin CanvasKit. The scoped worker is registered in install.js.
_flutter.loader.load({
  config: {canvasKitBaseUrl: new URL('canvaskit/', document.baseURI).href},
  onEntrypointLoaded: async initializer => {
    try {
      const engine = await initializer.initializeEngine();
      await engine.runApp();
      document.querySelector('#loading').hidden = true;
    } catch (error) {
      window.kalRouteLoadError();
      console.error(error);
    }
  },
}).catch(window.kalRouteLoadError);
