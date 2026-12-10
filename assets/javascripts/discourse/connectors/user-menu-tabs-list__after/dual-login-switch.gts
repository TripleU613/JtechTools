import Component from "@glimmer/component";
import { fn } from "@ember/helper";
import { action } from "@ember/object";
import { service } from "@ember/service";
import DButton from "discourse/components/d-button";
import avatar from "discourse/helpers/avatar";
import { i18n } from "discourse-i18n";
import type DualLoginService from "../../services/dual-login.ts";
import type {
  DualLoginAccount,
  DualLoginCurrentUser,
} from "../../services/dual-login.ts";

// Under the user menu's tabs, the avatar of each account this browser can
// switch to from the one in use: linked to it and signed in here. One click
// switches.
export default class DualLoginSwitch extends Component {
  @service declare currentUser: DualLoginCurrentUser | null;
  @service declare dualLogin: DualLoginService;

  get accounts(): DualLoginAccount[] {
    return (
      this.currentUser?.jtech_dual_login?.accounts.filter(
        (account) => account.signed_in
      ) ?? []
    );
  }

  label = (account: DualLoginAccount): string =>
    i18n("dual_login.switch_to", { username: account.username });

  @action
  switchAccount(account: DualLoginAccount) {
    this.dualLogin.switchTo(account.id);
  }

  <template>
    {{#if this.accounts.length}}
      <div class="dual-login-switch">
        {{#each this.accounts as |account|}}
          <DButton
            @action={{fn this.switchAccount account}}
            @disabled={{this.dualLogin.busy}}
            @translatedAriaLabel={{this.label account}}
            @translatedTitle={{this.label account}}
            class="btn-flat dual-login-switch__account"
            data-user-id={{account.id}}
          >
            {{avatar account imageSize="small"}}
          </DButton>
        {{/each}}
      </div>
    {{/if}}
  </template>
}
