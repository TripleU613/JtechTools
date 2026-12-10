import Component from "@glimmer/component";
import { action } from "@ember/object";
import { service } from "@ember/service";
import DButton from "discourse/components/d-button";
import avatar from "discourse/helpers/avatar";
import { i18n } from "discourse-i18n";
import type DualLoginService from "../../services/dual-login.ts";
import type {
  DualLoginCurrentUser,
  DualLoginPartner,
} from "../../services/dual-login.ts";

// The other account's avatar under the user menu's tabs, once this browser
// is signed in to both. One click switches.
export default class DualLoginSwitch extends Component {
  @service declare currentUser: DualLoginCurrentUser | null;
  @service declare dualLogin: DualLoginService;

  get partner(): DualLoginPartner | null {
    const state = this.currentUser?.jtech_dual_login;
    return state?.linked ? state.partner : null;
  }

  get label(): string {
    return i18n("dual_login.switch_to", {
      username: this.partner?.username ?? "",
    });
  }

  @action
  switchAccount() {
    if (this.partner) {
      this.dualLogin.switchTo(this.partner.id);
    }
  }

  <template>
    {{#if this.partner}}
      <DButton
        @action={{this.switchAccount}}
        @disabled={{this.dualLogin.busy}}
        @translatedAriaLabel={{this.label}}
        @translatedTitle={{this.label}}
        class="btn-flat dual-login-switch"
      >
        {{avatar this.partner imageSize="small"}}
      </DButton>
    {{/if}}
  </template>
}
