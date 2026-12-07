import { tracked } from "@glimmer/tracking";

// Shared by the toolbar button and the button in the editor.
class GtscribeState {
  @tracked available = false;
  @tracked listening = false;
  @tracked icon = "microphone-lines";
}

export default new GtscribeState();
