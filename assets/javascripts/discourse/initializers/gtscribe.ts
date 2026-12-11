import type Owner from "@ember/owner";
import { ajax } from "discourse/lib/ajax";
import { withPluginApi } from "discourse/lib/plugin-api";
import { i18n } from "discourse-i18n";
import GtscribeEditorMic from "../components/gtscribe-editor-mic.gts";
import {
  type DictationHandle,
  MicrophoneError,
  RelayError,
  startDictation,
} from "../lib/gtscribe-client.ts";
import state from "../lib/gtscribe-state.ts";

interface GtscribeSiteSettings {
  jtech_enabled?: boolean;
  gtscribe_enabled?: boolean;
  gtscribe_relay_url?: string;
  gtscribe_allowed_groups?: string;
  gtscribe_locale?: string;
  gtscribe_clean?: boolean;
  gtscribe_button_icon?: string;
}

interface GtscribeUser {
  groups?: { id: number }[];
}

interface ToolbarSelection {
  start: number;
  end: number;
  pre?: string;
}

interface ToolbarEventLike {
  selected?: ToolbarSelection;
  addText?: (text: string) => void;
}

interface DialogServiceLike {
  alert: (message: string) => void;
}

interface ActiveSession {
  dictation: DictationHandle;
  commit: (text: string) => void;
}

// Characters that Markdown would read as formatting, escaped so that dictated
// text stays as spoken; and the starts of lists, headings and quotes.
function escapeMarkdown(text: string): string {
  return text
    .replace(/[\\`*_[\]<>#|~&]/g, "\\$&")
    .replace(/^(\d+)([.)])/, "$1\\$2")
    .replace(/^([-+=])/, "$1");
}

// Adds a dictation button to the composer toolbar. While listening, the
// current hypothesis replaces the previous one at the cursor; pressing the
// button again keeps the final text.
export default {
  name: "jtech-gtscribe",

  initialize(container: Owner) {
    const siteSettings = container.lookup(
      "service:site-settings"
    ) as GtscribeSiteSettings;
    if (!siteSettings.jtech_enabled || !siteSettings.gtscribe_enabled) {
      return;
    }

    const url = siteSettings.gtscribe_relay_url?.trim();
    if (!url) {
      return;
    }

    const user = container.lookup(
      "service:current-user"
    ) as GtscribeUser | null;
    if (!user) {
      return;
    }

    const groups = (siteSettings.gtscribe_allowed_groups || "")
      .split("|")
      .filter(Boolean)
      .map(Number);
    if (
      groups.length &&
      !user.groups?.some((group) => groups.includes(group.id))
    ) {
      return;
    }

    const locale = siteSettings.gtscribe_locale?.trim() || undefined;
    const buttonIcon =
      siteSettings.gtscribe_button_icon?.trim() || "microphone-lines";
    let session: ActiveSession | null = null;
    let pass: { value: string; expiry: number } | null = null;

    // Without a pass (none configured, or the request failed) the relay
    // still serves the member, within its per-address limits.
    async function memberPass(): Promise<string | undefined> {
      if (pass && pass.expiry - Date.now() / 1000 > 300) {
        return pass.value;
      }
      try {
        const result = (await ajax("/gtscribe/pass")) as { pass: string };
        pass = {
          value: result.pass,
          expiry: Number(result.pass.split(/[._]/)[0]),
        };
        return pass.value;
      } catch {
        return undefined;
      }
    }

    function showError(error: unknown) {
      let message: string;
      if (error instanceof MicrophoneError) {
        message = i18n("gtscribe.error_microphone");
      } else if (error instanceof RelayError) {
        message = i18n("gtscribe.error_relay");
      } else {
        const detail = error instanceof Error ? error.message : String(error);
        message = i18n("gtscribe.error_generic", { message: detail });
      }
      (container.lookup("service:dialog") as DialogServiceLike).alert(message);
    }

    function setListening(on: boolean) {
      state.listening = on;
      const button = document.querySelector<HTMLElement>(
        ".d-editor-button-bar .gtscribe-button"
      );
      button?.classList.toggle("gtscribe-listening", on);
      button?.setAttribute("aria-pressed", String(on));
      button?.setAttribute(
        "title",
        i18n(on ? "gtscribe.stop" : "gtscribe.start")
      );
    }

    function draftWriter(
      toolbarEvent: ToolbarEventLike | undefined
    ): ((text: string) => void) | null {
      const editor = document.querySelector(".d-editor-input");
      if (editor instanceof HTMLTextAreaElement) {
        const start = editor.selectionStart;
        const needsSpace =
          start > 0 && !/\s/.test(editor.value[start - 1] || "");
        let length = editor.selectionEnd - start;
        return (text: string) => {
          const value = (needsSpace && text ? " " : "") + text;
          editor.setRangeText(value, start, start + length, "end");
          length = value.length;
          editor.dispatchEvent(new Event("input", { bubbles: true }));
        };
      }

      const selected = toolbarEvent?.selected;
      if (!selected || typeof toolbarEvent?.addText !== "function") {
        return null;
      }
      const addText = toolbarEvent.addText.bind(toolbarEvent);
      const start = selected.start;
      const needsSpace = /\S$/.test(selected.pre || "");
      let length = selected.end - start;
      return (text: string) => {
        if (!text) {
          return;
        }
        selected.start = start;
        selected.end = start + length;
        addText((needsSpace ? "&#32;" : "") + escapeMarkdown(text));
        length = (needsSpace ? 1 : 0) + text.length;
      };
    }

    state.icon = buttonIcon;
    state.available = true;

    withPluginApi((api) => {
      api.renderInOutlet("after-d-editor", GtscribeEditorMic);

      api.onToolbarCreate((toolbar) => {
        toolbar.addButton({
          id: "gtscribe-dictate",
          // Hidden: the button in the editor's corner presses it.
          group: "fontStyles",
          unshift: true,
          icon: buttonIcon,
          className: "gtscribe-button",
          title: "gtscribe.start",
          perform: async (toolbarEvent: ToolbarEventLike) => {
            if (session) {
              const current = session;
              session = null;
              setListening(false);
              try {
                current.commit(await current.dictation.finish());
              } catch (error) {
                showError(error);
              }
              return;
            }

            const replace = draftWriter(toolbarEvent);
            if (!replace) {
              return;
            }

            try {
              const dictation = await startDictation({
                url,
                onPartial: replace,
                locale,
                pass: await memberPass(),
                clean: siteSettings.gtscribe_clean,
              });
              session = { dictation, commit: replace };
              setListening(true);
            } catch (error) {
              showError(error);
            }
          },
        });
      });

      api.onAppEvent("composer:closed", () => {
        session?.dictation.cancel();
        session = null;
        state.listening = false;
      });
    });
  },
};
