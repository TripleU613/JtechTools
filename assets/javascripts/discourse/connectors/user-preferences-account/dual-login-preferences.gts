import Component from "@glimmer/component";
import { action } from "@ember/object";
import { service } from "@ember/service";
import DButton from "discourse/components/d-button";
import avatar from "discourse/helpers/avatar";
import type ModalService from "discourse/services/modal";
import { i18n } from "discourse-i18n";
import DualLoginAdd from "../../components/modal/dual-login-add.gts";
import type DualLoginService from "../../services/dual-login.ts";
import type {
  DualLoginCurrentUser,
  DualLoginState,
} from "../../services/dual-login.ts";

interface DualLoginPreferencesSignature {
  Args: { outletArgs?: Record<string, unknown> };
}

// "Second account" on your own account preferences, when an admin paired
// you with another account: add it to this browser, switch, or sign this
// browser out of it.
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

  get username(): string {
    return this.state?.partner.username ?? "";
  }

  @action
  add() {
    if (this.state) {
      this.modal.show(DualLoginAdd, {
        model: { partner: this.state.partner },
      });
    }
  }

  @action
  switchAccount() {
    if (this.state) {
      this.dualLogin.switchTo(this.state.partner.id);
    }
  }

  @action
  logOut() {
    if (this.state) {
      this.dualLogin.logOutOf(this.state.partner.id);
    }
  }

  <template>
    {{#if this.state}}
      <div class="control-group dual-login-preferences">
        <label class="control-label">
          {{i18n "dual_login.second_account"}}
        </label>
        <div class="controls">
          <div class="dual-login-preferences__account">
            {{avatar this.state.partner imageSize="small"}}
            {{#if this.state.linked}}
              <span>{{i18n
                  "dual_login.signed_in"
                  username=this.username
                }}</span>
            {{else}}
              <span>@{{this.username}}</span>
            {{/if}}
          </div>
          <div class="dual-login-preferences__actions">
            {{#if this.state.linked}}
              <DButton
                @action={{this.switchAccount}}
                @disabled={{this.dualLogin.busy}}
                @translatedLabel={{i18n
                  "dual_login.switch_to"
                  username=this.username
                }}
                class="btn-primary dual-login-preferences__switch"
              />
              <DButton
                @action={{this.logOut}}
                @disabled={{this.dualLogin.busy}}
                @translatedLabel={{i18n
                  "dual_login.log_out_of"
                  username=this.username
                }}
                class="btn-default dual-login-preferences__log-out"
              />
            {{else}}
              <DButton
                @action={{this.add}}
                @disabled={{this.dualLogin.busy}}
                @translatedLabel={{i18n
                  "dual_login.add"
                  username=this.username
                }}
                class="btn-default dual-login-preferences__add"
              />
            {{/if}}
          </div>
        </div>
      </div>
    {{/if}}
  </template>
}
