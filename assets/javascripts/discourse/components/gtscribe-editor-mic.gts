import Component from "@glimmer/component";
import { action } from "@ember/object";
import DButton from "discourse/components/d-button";
import { i18n } from "discourse-i18n";
import state from "../lib/gtscribe-state.ts";

// A dictation button in the corner of the editor, where it is seen, and
// "Listening…" beside it while dictating. Both press the toolbar's button,
// which knows the editor.
export default class GtscribeEditorMic extends Component {
  get title() {
    return i18n(state.listening ? "gtscribe.stop" : "gtscribe.start");
  }

  @action
  toggle(event: Event) {
    const from = event.target as HTMLElement;
    const editor = from.closest("#reply-control") ?? from.closest(".d-editor");
    editor
      ?.querySelector<HTMLElement>(".d-editor-button-bar .gtscribe-button")
      ?.click();
  }

  <template>
    {{#if state.available}}
      <div class="gtscribe-editor-mic">
        {{#if state.listening}}
          <DButton
            class="btn-small gtscribe-editor-mic__listening"
            @action={{this.toggle}}
            @forwardEvent={{true}}
            @preventFocus={{true}}
            @translatedLabel={{i18n "gtscribe.listening"}}
            @translatedTitle={{this.title}}
          />
        {{/if}}
        <DButton
          class="btn-primary btn-icon gtscribe-editor-mic__button
            {{if state.listening '--listening'}}"
          @action={{this.toggle}}
          @ariaPressed={{state.listening}}
          @forwardEvent={{true}}
          @icon={{state.icon}}
          @preventFocus={{true}}
          @translatedTitle={{this.title}}
        />
      </div>
    {{/if}}
  </template>
}
