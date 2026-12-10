import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { fn, hash } from "@ember/helper";
import { action } from "@ember/object";
import type Owner from "@ember/owner";
import { service } from "@ember/service";
import type { ComponentLike } from "@glint/template";
import { not } from "truth-helpers";
import ConditionalLoadingSpinner from "discourse/components/conditional-loading-spinner";
import DButton from "discourse/components/d-button";
import type DialogService from "discourse/dialog-holder/services/dialog";
import avatar from "discourse/helpers/avatar";
import { ajax } from "discourse/lib/ajax";
import { popupAjaxError } from "discourse/lib/ajax-error";
import { longDate } from "discourse/lib/formatter";
import getURL from "discourse/lib/get-url";
import UntypedUserChooser from "discourse/select-kit/components/user-chooser";
import { i18n } from "discourse-i18n";

const BASE = "/jtech-dual-login/admin";

// ── Payload (DiscourseDualLogin::Presenter.admin_index) ─────────────────

interface PairUser {
  id: number;
  username: string;
  name?: string | null;
  avatar_template: string;
  // Why this account can't use dual login now, if it can't.
  cant_use: string | null;
}

interface Pair {
  id: number;
  users: [PairUser, PairUser];
  granted_by: { id: number; username: string } | null;
  created_at: string;
  browsers: number;
  last_switched_at: string | null;
}

interface AdminIndex {
  enabled: boolean;
  local_logins: boolean;
  grants: Pair[];
}

interface UserChooserSignature {
  Element: HTMLElement;
  Args: {
    value: string[];
    onChange: (usernames: string[]) => void;
    options?: { maximum?: number; excludeCurrentUser?: boolean };
  };
}
const UserChooser =
  UntypedUserChooser as unknown as ComponentLike<UserChooserSignature>;

// The Dual login tab: pair two accounts so their owner can be signed in to
// both in one browser, and unpair them. What paired users do with it is in
// the staff action log.
export default class DualLoginAdmin extends Component {
  @service declare dialog: DialogService;

  @tracked index: AdminIndex | null = null;
  @tracked loading = true;
  @tracked busy = false;
  @tracked first: string[] = [];
  @tracked second: string[] = [];

  logUrl = getURL("/admin/logs/staff_action_logs");

  userUrl = (user: PairUser): string =>
    getURL(`/admin/users/${user.id}/${encodeURIComponent(user.username)}`);

  date = (value: string | null): string => (value ? longDate(value) : "—");

  constructor(owner: Owner, args: object) {
    super(owner, args);
    this.load();
  }

  get canPair(): boolean {
    return (
      !this.busy &&
      !!this.index?.enabled &&
      this.first.length === 1 &&
      this.second.length === 1 &&
      this.first[0] !== this.second[0]
    );
  }

  async load() {
    try {
      this.index = (await ajax(BASE)) as AdminIndex;
    } catch (error) {
      popupAjaxError(error);
    } finally {
      this.loading = false;
    }
  }

  @action
  setFirst(usernames: string[]) {
    this.first = usernames.slice(-1);
  }

  @action
  setSecond(usernames: string[]) {
    this.second = usernames.slice(-1);
  }

  @action
  async pair() {
    if (!this.canPair) {
      return;
    }
    this.busy = true;
    try {
      this.index = (await ajax(`${BASE}/grants`, {
        type: "POST",
        data: { usernames: [this.first[0], this.second[0]] },
      })) as AdminIndex;
      this.first = [];
      this.second = [];
    } catch (error) {
      popupAjaxError(error);
    } finally {
      this.busy = false;
    }
  }

  @action
  unpair(pair: Pair) {
    this.dialog.yesNoConfirm({
      message: i18n("dual_login.admin.unpair_confirm", {
        first: pair.users[0].username,
        second: pair.users[1].username,
      }),
      didConfirm: () => this.destroyPair(pair),
    });
  }

  async destroyPair(pair: Pair) {
    this.busy = true;
    try {
      this.index = (await ajax(`${BASE}/grants/${pair.id}`, {
        type: "DELETE",
      })) as AdminIndex;
    } catch (error) {
      popupAjaxError(error);
    } finally {
      this.busy = false;
    }
  }

  <template>
    <div class="dual-login-admin">
      <ConditionalLoadingSpinner @condition={{this.loading}}>
        {{#if this.index}}
          {{#unless this.index.enabled}}
            <p class="dual-login-admin__notice">{{i18n
                "dual_login.admin.off"
              }}</p>
          {{/unless}}
          {{#unless this.index.local_logins}}
            <p class="dual-login-admin__notice">{{i18n
                "dual_login.admin.local_logins_off"
              }}</p>
          {{/unless}}

          <section class="dual-login-admin__card">
            <h3>{{i18n "dual_login.admin.pair"}}</h3>
            <div class="dual-login-admin__form">
              <UserChooser
                class="dual-login-admin__first"
                @onChange={{this.setFirst}}
                @options={{hash maximum=1 excludeCurrentUser=false}}
                @value={{this.first}}
              />
              <UserChooser
                class="dual-login-admin__second"
                @onChange={{this.setSecond}}
                @options={{hash maximum=1 excludeCurrentUser=false}}
                @value={{this.second}}
              />
              <DButton
                @action={{this.pair}}
                @disabled={{not this.canPair}}
                @label="dual_login.admin.pair_button"
                class="btn-primary dual-login-admin__pair"
              />
            </div>
          </section>

          <section class="dual-login-admin__card">
            {{#if this.index.grants.length}}
              <table class="dual-login-admin__pairs">
                <thead>
                  <tr>
                    <th>{{i18n "dual_login.admin.accounts"}}</th>
                    <th>{{i18n "dual_login.admin.paired_by"}}</th>
                    <th>{{i18n "dual_login.admin.date"}}</th>
                    <th>{{i18n "dual_login.admin.browsers"}}</th>
                    <th>{{i18n "dual_login.admin.last_switch"}}</th>
                    <th></th>
                  </tr>
                </thead>
                <tbody>
                  {{#each this.index.grants as |pair|}}
                    <tr class="dual-login-admin__pair-row">
                      <td>
                        {{#each pair.users as |user|}}
                          <div class="dual-login-admin__user">
                            <a href={{this.userUrl user}}>
                              {{avatar user imageSize="tiny"}}
                              @{{user.username}}
                            </a>
                            {{#if user.cant_use}}
                              <span class="dual-login-admin__cant-use">{{i18n
                                  "dual_login.admin.cant_use"
                                  reason=user.cant_use
                                }}</span>
                            {{/if}}
                          </div>
                        {{/each}}
                      </td>
                      <td>
                        {{#if pair.granted_by}}
                          @{{pair.granted_by.username}}
                        {{else}}
                          —
                        {{/if}}
                      </td>
                      <td>{{this.date pair.created_at}}</td>
                      <td>{{pair.browsers}}</td>
                      <td>{{this.date pair.last_switched_at}}</td>
                      <td>
                        <DButton
                          @action={{fn this.unpair pair}}
                          @disabled={{this.busy}}
                          @label="dual_login.admin.unpair"
                          class="btn-danger dual-login-admin__unpair"
                        />
                      </td>
                    </tr>
                  {{/each}}
                </tbody>
              </table>
            {{else}}
              <p>{{i18n "dual_login.admin.none"}}</p>
            {{/if}}
            <p class="dual-login-admin__log">
              <a href={{this.logUrl}}>{{i18n
                  "dual_login.admin.activity_log"
                }}</a>
            </p>
          </section>
        {{/if}}
      </ConditionalLoadingSpinner>
    </div>
  </template>
}
