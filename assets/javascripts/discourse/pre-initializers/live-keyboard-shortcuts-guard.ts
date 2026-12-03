import type Application from "@ember/application";

interface InitializerEntry {
  name?: string;
  after?: string | string[];
}

export default {
  name: "jtech-live-keyboard-shortcuts-guard",

  // Upstream Discourse's bundled `live` plugin declares
  // `after: ["inject-objects", "chat-keyboard-shortcuts"]`, which crashes
  // Ember's initializer topsort when `live_enabled` is on and `chat_enabled`
  // is off. Strip missing `after` entries from `live-keyboard-shortcuts`
  // before instanceInitializers run; no-op when Chat is on or Live is off.
  initialize(_container: unknown, app: Application) {
    const ctor = app.constructor as unknown as {
      instanceInitializers?: Record<string, InitializerEntry | undefined>;
    };
    const map = ctor.instanceInitializers;
    if (!map) {
      return;
    }

    const live = map["live-keyboard-shortcuts"];
    if (!live || !live.after) {
      return;
    }

    const existing = new Set(
      Object.values(map)
        .map((entry) => entry?.name)
        .filter((name): name is string => Boolean(name))
    );

    if (Array.isArray(live.after)) {
      live.after = live.after.filter((dep) => existing.has(dep));
    } else if (!existing.has(live.after)) {
      delete live.after;
    }
  },
};
