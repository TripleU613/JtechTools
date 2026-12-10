import Component from "@glimmer/component";
import getURL from "discourse/lib/get-url";
import { i18n } from "discourse-i18n";

interface DualLoginPartnerSummary {
  id: number;
  username: string;
  avatar_template: string;
}

interface DualLoginPartnerSignature {
  Args: { outletArgs?: Record<string, unknown> };
}

// "Dual login: @bob" on the admin user page. The serializer sends the
// partner to admins only.
export default class DualLoginPartner extends Component<DualLoginPartnerSignature> {
  get partner(): DualLoginPartnerSummary | null {
    const model = this.args.outletArgs?.model as
      | { jtech_dual_login_partner?: DualLoginPartnerSummary | null }
      | undefined;
    return model?.jtech_dual_login_partner ?? null;
  }

  get url(): string {
    const partner = this.partner;
    return partner
      ? getURL(
          `/admin/users/${partner.id}/${encodeURIComponent(partner.username)}`
        )
      : "";
  }

  <template>
    {{#if this.partner}}
      <section class="details dual-login-partner">
        <div class="display-row">
          <div class="field">{{i18n "dual_login.admin.title"}}</div>
          <div class="value">
            <a href={{this.url}}>@{{this.partner.username}}</a>
          </div>
        </div>
      </section>
    {{/if}}
  </template>
}
