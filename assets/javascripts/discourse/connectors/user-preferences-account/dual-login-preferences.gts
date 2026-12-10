import Component from "@glimmer/component";
import { fn } from "@ember/helper";
import { action } from "@ember/object";
import { service } from "@ember/service";
import { or } from "truth-helpers";
import DButton from "discourse/components/d-button";
import avatar from "discourse/helpers/avatar";
import type ModalService from "discourse/services/modal";
import { i18n } from "discourse-i18n";
import DualLoginAdd from "../../components/modal/dual-login-add.gts";
import type DualLoginService from "../../services/dual-login.ts";
import type {
  DualLoginAccount,
  DualLoginCurrentUser,
  DualLoginState,
} from "../../services/dual-login.ts";

interface DualLoginPreferencesSignature {
  Args: { outletArgs?: Record<string, unknown> };
}

// "Linked accounts" on your own account preferences: each account an admin
// linked to this one, to add to this browser, switch to, or sign this
// browser out of.
export default class DualLoginPreferences extends Component<DualLoginPreferencesSignature> {
  @service declare currentUser: DualLoginCurrentUser | null;
  @service declare dualLogin: DualLoginService;
  @service declare modal: ModalService;

  // Only on your own page: staff opening someone else's never see it.
  get state(): DualLoginState | null {
    const model = this.args.outletArgs?.model as { id?: number } | undefined;
    const state = this.currentUser?.jtech_dual_login;
    if (!state || !model || model.id !== this.currentUser?.id) {
      return null;
    }
    return state;
  }

  // The limit only matters while there's an account left to add.
  get showFull(): boolean {
    const state = this.state;
    return (
      !!state?.browser_full &&
      state.accounts.some((account) => !account.signed_in)
    );
  }

  label = (key: string, account: DualLoginAccount): string =>
    i18n(`dual_login.${key}`, { username: account.username });

  @action
  add(account: DualLoginAccount) {
    this.modal.show(DualLoginAdd, { model: { account } });
  }

  @action
  switchAccount(account: DualLoginAccount) {
    this.dualLogin.switchTo(account.id);
  }

  @action
  logOut(account: DualLoginAccount) {
    this.dualLogin.logOutOf(account.id);
  }

  <template>
    {{#if this.state}}
      <div class="control-group dual-login-preferences">
        <label class="control-label">
          {{i18n "dual_login.linked_accounts"}}
        </label>
        <div class="controls">
          {{#each this.state.accounts as |account|}}
            <div
              class="dual-login-preferences__row"
              data-user-id={{account.id}}
            >
              <div class="dual-login-preferences__account">
                {{avatar account imageSize="small"}}
                <span>@{{account.username}}</span>
                {{#if account.signed_in}}
                  <span class="dual-login-preferences__signed-in">{{i18n
                      "dual_login.signed_in"
                    }}</span>
                {{/if}}
              </div>
              <div class="dual-login-preferences__actions">
                {{#if account.signed_in}}
                  <DButton
                    @action={{fn this.switchAccount account}}
                    @disabled={{this.dualLogin.busy}}
                    @translatedLabel={{this.label "switch_to" account}}
                    class="btn-primary dual-login-preferences__switch"
                  />
                  <DButton
                    @action={{fn this.logOut account}}
                    @disabled={{this.dualLogin.busy}}
                    @translatedLabel={{this.label "log_out_of" account}}
                    class="btn-default dual-login-preferences__log-out"
                  />
                {{else}}
                  <DButton
                    @action={{fn this.add account}}
                    @disabled={{or this.dualLogin.busy this.state.browser_full}}
                    @translatedLabel={{this.label "add" account}}
                    class="btn-default dual-login-preferences__add"
                  />
                {{/if}}
              </div>
            </div>
          {{/each}}
          {{#if this.showFull}}
            <p class="dual-login-preferences__full">{{i18n
                "dual_login.browser_full"
                count=this.state.browser_limit
              }}</p>
          {{/if}}
        </div>
      </div>
    {{/if}}
  </template>
}
