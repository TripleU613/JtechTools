import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { fn } from "@ember/helper";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import { service } from "@ember/service";
import type { ComponentLike } from "@glint/template";
import { not } from "truth-helpers";
import DButton from "discourse/components/d-button";
import DModal from "discourse/components/d-modal";
import { getWebauthnCredential } from "discourse/lib/webauthn";
import { SECOND_FACTOR_METHODS } from "discourse/models/user";
import UntypedDSecondFactorInput from "discourse/ui-kit/d-second-factor-input";
import { i18n } from "discourse-i18n";
import type {
  DualLoginAccount,
  DualLoginAddPayload,
  DualLoginAddResult,
} from "../../services/dual-login.ts";
import type DualLoginService from "../../services/dual-login.ts";

// Core declares it as Component<any>.
const DSecondFactorInput =
  UntypedDSecondFactorInput as unknown as ComponentLike<{
    Element: HTMLInputElement;
    Args: {
      secondFactorMethod?: number;
      onChange: (value: string) => void;
      onFill?: (value: string) => void;
    };
  }>;

interface DualLoginAddSignature {
  Args: {
    model: { account: DualLoginAccount };
    closeModal: () => void;
  };
}

// Signs this browser in to a linked account as well. It is core's own
// password login: the same two-factor steps, sent to /jtech-dual-login/link,
// which signs in the account with this id, and only if an admin linked it to
// the one in use, whatever name the browser holds.
export default class DualLoginAdd extends Component<DualLoginAddSignature> {
  @service declare dualLogin: DualLoginService;

  @tracked password = "";
  @tracked flash: string | null = null;

  // Set once the server asks for a second factor.
  @tracked secondFactor: DualLoginAddResult | null = null;
  @tracked secondFactorMethod: number = SECOND_FACTOR_METHODS.TOTP;
  @tracked secondFactorToken = "";

  get account(): DualLoginAccount {
    return this.args.model.account;
  }

  get busy(): boolean {
    return this.dualLogin.busy;
  }

  get usingSecurityKey(): boolean {
    return this.secondFactorMethod === SECOND_FACTOR_METHODS.SECURITY_KEY;
  }

  get usingCode(): boolean {
    return (
      this.secondFactorMethod === SECOND_FACTOR_METHODS.TOTP ||
      this.secondFactorMethod === SECOND_FACTOR_METHODS.BACKUP_CODE
    );
  }

  get codeDescription(): string {
    return this.secondFactorMethod === SECOND_FACTOR_METHODS.BACKUP_CODE
      ? i18n("login.second_factor_backup_description")
      : i18n("login.second_factor_description");
  }

  get showTotpToggle(): boolean {
    return (
      !!this.secondFactor?.totp_enabled &&
      this.secondFactorMethod !== SECOND_FACTOR_METHODS.TOTP
    );
  }

  get showBackupToggle(): boolean {
    return (
      !!this.secondFactor?.backup_enabled &&
      this.secondFactorMethod !== SECOND_FACTOR_METHODS.BACKUP_CODE
    );
  }

  get showSecurityKeyToggle(): boolean {
    return !!this.secondFactor?.security_key_enabled && !this.usingSecurityKey;
  }

  get canSubmit(): boolean {
    if (this.busy || this.password.length === 0) {
      return false;
    }
    return !this.secondFactor || this.secondFactorToken.trim().length > 0;
  }

  @action
  updatePassword(event: Event) {
    this.password = (event.target as HTMLInputElement).value;
  }

  @action
  updateToken(value: string) {
    this.secondFactorToken = value;
  }

  @action
  fillToken(value: string) {
    this.secondFactorToken = value;
    this.submit();
  }

  @action
  useMethod(method: number) {
    this.secondFactorMethod = method;
    this.secondFactorToken = "";
    this.flash = null;
  }

  @action
  onSubmit(event: Event) {
    event.preventDefault();
    this.submit();
  }

  @action
  submit() {
    if (!this.canSubmit) {
      return;
    }
    const payload: DualLoginAddPayload = {
      user_id: this.account.id,
      password: this.password,
    };
    if (this.secondFactor) {
      payload.second_factor_token = this.secondFactorToken.trim();
      payload.second_factor_method = this.secondFactorMethod;
    }
    this.send(payload);
  }

  @action
  useSecurityKey() {
    const challenge = this.secondFactor?.challenge;
    const allowed = this.secondFactor?.allowed_credential_ids ?? [];
    if (!challenge || this.busy) {
      return;
    }
    getWebauthnCredential(
      challenge,
      allowed,
      (credential: Record<string, string>) =>
        this.send({
          user_id: this.account.id,
          password: this.password,
          second_factor_token: credential,
          second_factor_method: SECOND_FACTOR_METHODS.SECURITY_KEY,
        }),
      (error: string) => {
        this.flash = error;
      }
    );
  }

  async send(payload: DualLoginAddPayload) {
    this.flash = null;
    const result = await this.dualLogin.addAccount(payload);
    if (!result?.error) {
      // Success navigates away; null means the error was shown already.
      return;
    }

    if (
      !this.secondFactor &&
      (result.totp_enabled || result.security_key_enabled)
    ) {
      this.secondFactor = result;
      this.secondFactorMethod = result.security_key_enabled
        ? SECOND_FACTOR_METHODS.SECURITY_KEY
        : SECOND_FACTOR_METHODS.TOTP;
      this.secondFactorToken = "";
      return;
    }

    if (result.reason === "expired") {
      this.flash = i18n("dual_login.password_expired", {
        username: this.account.username,
      });
      return;
    }

    // A wrong code asks again with a fresh security key challenge.
    if (this.secondFactor && result.challenge) {
      this.secondFactor = { ...this.secondFactor, challenge: result.challenge };
    }
    this.flash = result.error;
  }

  <template>
    <DModal
      @closeModal={{@closeModal}}
      @flash={{this.flash}}
      @flashType="error"
      @title={{i18n "dual_login.add" username=this.account.username}}
      class="dual-login-add-modal"
    >
      <:body>
        <form class="dual-login-add" {{on "submit" this.onSubmit}}>
          {{! For password managers: the saved password of this account. }}
          <input
            autocomplete="username"
            class="dual-login-add__username"
            hidden
            name="username"
            readonly
            type="text"
            value={{this.account.username}}
          />

          {{#if this.secondFactor}}
            {{#if this.usingSecurityKey}}
              <p>{{i18n "login.security_key_description"}}</p>
              <DButton
                @action={{this.useSecurityKey}}
                @disabled={{this.busy}}
                @label="dual_login.use_security_key"
                class="btn-primary dual-login-add__security-key"
              />
            {{else}}
              <p>{{this.codeDescription}}</p>
              <DSecondFactorInput
                @onChange={{this.updateToken}}
                @onFill={{this.fillToken}}
                @secondFactorMethod={{this.secondFactorMethod}}
              />
            {{/if}}

            <div class="dual-login-add__methods">
              {{#if this.showTotpToggle}}
                <DButton
                  @action={{fn this.useMethod SECOND_FACTOR_METHODS.TOTP}}
                  @label="login.second_factor_toggle.totp"
                  class="btn-flat btn-text"
                />
              {{/if}}
              {{#if this.showBackupToggle}}
                <DButton
                  @action={{fn
                    this.useMethod
                    SECOND_FACTOR_METHODS.BACKUP_CODE
                  }}
                  @label="login.second_factor_toggle.backup_code"
                  class="btn-flat btn-text"
                />
              {{/if}}
              {{#if this.showSecurityKeyToggle}}
                <DButton
                  @action={{fn
                    this.useMethod
                    SECOND_FACTOR_METHODS.SECURITY_KEY
                  }}
                  @label="login.second_factor_toggle.security_key"
                  class="btn-flat btn-text"
                />
              {{/if}}
            </div>
          {{else}}
            <p class="dual-login-add__account">@{{this.account.username}}</p>
            <label class="dual-login-add__label" for="dual-login-add-password">
              {{i18n "dual_login.password"}}
            </label>
            <input
              autocomplete="current-password"
              autofocus="autofocus"
              class="dual-login-add__password"
              id="dual-login-add-password"
              name="password"
              type="password"
              value={{this.password}}
              {{on "input" this.updatePassword}}
            />
          {{/if}}

          {{! Enter submits the form. }}
          <button hidden type="submit"></button>
        </form>
      </:body>
      <:footer>
        {{#unless this.usingSecurityKey}}
          <DButton
            @action={{this.submit}}
            @disabled={{not this.canSubmit}}
            @label="dual_login.sign_in"
            class="btn-primary dual-login-add__submit"
          />
        {{/unless}}
        <DButton @action={{@closeModal}} @label="cancel" class="btn-flat" />
      </:footer>
    </DModal>
  </template>
}
