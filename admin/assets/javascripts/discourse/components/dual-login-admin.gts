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

interface LinkUser {
  id: number;
  username: string;
  name?: string | null;
  avatar_template: string;
  // Why this account can't use dual login now, if it can't.
  cant_use: string | null;
}

// One link: two accounts. An account in several links shows in several rows.
interface Link {
  id: number;
  users: [LinkUser, LinkUser];
  granted_by: { id: number; username: string } | null;
  created_at: string;
  browsers: number;
  last_switched_at: string | null;
}

interface AdminIndex {
  enabled: boolean;
  local_logins: boolean;
  // The most accounts one account can be linked to.
  max_accounts: number;
  grants: Link[];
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

// The Dual login tab: link two accounts so whoever holds both can be signed
// in to both in one browser, and unlink them. Links don't chain. What linked
// users do with it is in the staff action log.
export default class DualLoginAdmin extends Component {
  @service declare dialog: DialogService;

  @tracked index: AdminIndex | null = null;
  @tracked loading = true;
  @tracked busy = false;
  @tracked first: string[] = [];
  @tracked second: string[] = [];

  logUrl = getURL("/admin/logs/staff_action_logs");

  userUrl = (user: LinkUser): string =>
    getURL(`/admin/users/${user.id}/${encodeURIComponent(user.username)}`);

  date = (value: string | null): string => (value ? longDate(value) : "—");

  constructor(owner: Owner, args: object) {
    super(owner, args);
    this.load();
  }

  get canLink(): boolean {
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
  async link() {
    if (!this.canLink) {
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
  unlink(link: Link) {
    this.dialog.yesNoConfirm({
      message: i18n("dual_login.admin.unlink_confirm", {
        first: link.users[0].username,
        second: link.users[1].username,
      }),
      didConfirm: () => this.destroyLink(link),
    });
  }

  async destroyLink(link: Link) {
    this.busy = true;
    try {
      this.index = (await ajax(`${BASE}/grants/${link.id}`, {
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
            <h3>{{i18n "dual_login.admin.link"}}</h3>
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
                @action={{this.link}}
                @disabled={{not this.canLink}}
                @label="dual_login.admin.link_button"
                class="btn-primary dual-login-admin__link"
              />
            </div>
            <p class="dual-login-admin__limit">{{i18n
                "dual_login.admin.limit"
                count=this.index.max_accounts
              }}</p>
          </section>

          <section class="dual-login-admin__card">
            {{#if this.index.grants.length}}
              <table class="dual-login-admin__links">
                <thead>
                  <tr>
                    <th>{{i18n "dual_login.admin.accounts"}}</th>
                    <th>{{i18n "dual_login.admin.linked_by"}}</th>
                    <th>{{i18n "dual_login.admin.date"}}</th>
                    <th>{{i18n "dual_login.admin.browsers"}}</th>
                    <th>{{i18n "dual_login.admin.last_switch"}}</th>
                    <th></th>
                  </tr>
                </thead>
                <tbody>
                  {{#each this.index.grants as |link|}}
                    <tr class="dual-login-admin__link-row">
                      <td>
                        {{#each link.users as |user|}}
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
                        {{#if link.granted_by}}
                          @{{link.granted_by.username}}
                        {{else}}
                          —
                        {{/if}}
                      </td>
                      <td>{{this.date link.created_at}}</td>
                      <td>{{link.browsers}}</td>
                      <td>{{this.date link.last_switched_at}}</td>
                      <td>
                        <DButton
                          @action={{fn this.unlink link}}
                          @disabled={{this.busy}}
                          @label="dual_login.admin.unlink"
                          class="btn-danger dual-login-admin__unlink"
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
