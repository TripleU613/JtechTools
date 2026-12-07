import Component from "@glimmer/component";
import { action } from "@ember/object";
import DButton from "discourse/components/d-button";
import { i18n } from "discourse-i18n";
import state from "../lib/gtscribe-state.ts";

// The dictation button, in the corner of the editor, and "Listening…" beside
// it while dictating. Both press the hidden toolbar button, which carries the
// editor (Markdown or rich) to the dictation.
export default class GtscribeEditorMic extends Component {
  get title() {
    return i18n(state.listening ? "gtscribe.stop" : "gtscribe.start");
  }

  @action
  toggle() {
    const bar = ".d-editor-button-bar .gtscribe-button";
    (
      document.querySelector<HTMLElement>(`#reply-control ${bar}`) ??
      document.querySelector<HTMLElement>(bar)
    )?.click();
  }

  <template>
    {{#if state.available}}
      <div class="gtscribe-editor-mic">
        {{#if state.listening}}
          <DButton
            class="btn-flat gtscribe-editor-mic__listening"
            @action={{this.toggle}}
            @preventFocus={{true}}
            @translatedLabel={{i18n "gtscribe.listening"}}
            @translatedTitle={{this.title}}
          />
        {{/if}}
        <DButton
          class="btn-flat btn-icon gtscribe-editor-mic__button
            {{if state.listening '--listening'}}"
          @action={{this.toggle}}
          @ariaPressed={{state.listening}}
          @icon={{state.icon}}
          @preventFocus={{true}}
          @translatedTitle={{this.title}}
        />
      </div>
    {{/if}}
  </template>
}
