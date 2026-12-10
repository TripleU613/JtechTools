import Component from "@glimmer/component";
import getURL from "discourse/lib/get-url";
import { i18n } from "discourse-i18n";

interface DualLoginLinkedSummary {
  id: number;
  username: string;
  avatar_template: string;
}

interface DualLoginAccountsSignature {
  Args: { outletArgs?: Record<string, unknown> };
}

// "Dual login: @bob, @carol" on the admin user page: every account linked to
// this one. The serializer sends them to admins only.
export default class DualLoginAccounts extends Component<DualLoginAccountsSignature> {
  get accounts(): DualLoginLinkedSummary[] {
    const model = this.args.outletArgs?.model as
      | { jtech_dual_login_accounts?: DualLoginLinkedSummary[] | null }
      | undefined;
    return model?.jtech_dual_login_accounts ?? [];
  }

  url = (account: DualLoginLinkedSummary): string =>
    getURL(
      `/admin/users/${account.id}/${encodeURIComponent(account.username)}`
    );

  <template>
    {{#if this.accounts.length}}
      <section class="details dual-login-accounts">
        <div class="display-row">
          <div class="field">{{i18n "dual_login.admin.title"}}</div>
          <div class="value">
            {{#each this.accounts as |account|}}
              <a
                class="dual-login-accounts__account"
                href={{this.url account}}
              >@{{account.username}}</a>
            {{/each}}
          </div>
        </div>
      </section>
    {{/if}}
  </template>
}
