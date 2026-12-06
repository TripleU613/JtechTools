import Component from "@glimmer/component";
import { tracked } from "@glimmer/tracking";
import { fn } from "@ember/helper";
import { on } from "@ember/modifier";
import { action } from "@ember/object";
import type Owner from "@ember/owner";
import { service } from "@ember/service";
import DButton from "discourse/components/d-button";
import { ajax } from "discourse/lib/ajax";
import { extractError, popupAjaxError } from "discourse/lib/ajax-error";
import { eq } from "discourse/truth-helpers";
import { i18n } from "discourse-i18n";

interface DialogServiceLike {
  yesNoConfirm(options: {
    message: string;
    didConfirm: () => void | Promise<void>;
  }): void;
}

interface SubdomainRow {
  id: number;
  label: string;
  record_type: string;
  target: string;
  fqdns: string[];
  user_id?: number;
  username?: string;
}

interface SubdomainsResponse {
  configured: boolean;
  staff_only: boolean;
  eligible: boolean;
  is_staff: boolean;
  min_trust_level: number;
  max_per_user: number;
  domains: string[];
  allowed_types: string[];
  subdomains: SubdomainRow[];
  all_subdomains?: SubdomainRow[];
}

export default class MemberSubdomainsPage extends Component {
  @service declare dialog: DialogServiceLike;

  @tracked loading = true;
  @tracked saving = false;
  @tracked errorMessage: string | null = null;
  @tracked noticeMessage: string | null = null;
  @tracked data: SubdomainsResponse | null = null;

  @tracked newLabel = "";
  @tracked newType = "A";
  @tracked newTarget = "";

  @tracked editingId: number | null = null;
  @tracked editType = "A";
  @tracked editTarget = "";

  constructor(owner: Owner, args: Record<string, never>) {
    super(owner, args);
    this.load();
  }

  get canClaimMore(): boolean {
    if (!this.data || !this.data.configured || !this.data.eligible) {
      return false;
    }
    if (this.data.is_staff) {
      return true;
    }
    return this.data.subdomains.length < this.data.max_per_user;
  }

  get newTargetPlaceholder(): string {
    if (this.newType === "AAAA") {
      return i18n("member_subdomains.target_placeholder_aaaa");
    }
    if (this.newType === "CNAME") {
      return i18n("member_subdomains.target_placeholder_cname");
    }
    return i18n("member_subdomains.target_placeholder_a");
  }

  async load(): Promise<void> {
    this.loading = true;
    this.errorMessage = null;
    try {
      this.data = (await ajax("/jtech-subdomains")) as SubdomainsResponse;
    } catch (error) {
      this.errorMessage = extractError(error, i18n("generic_error"));
    } finally {
      this.loading = false;
    }
  }

  @action
  updateNewLabel(event: Event): void {
    this.newLabel = (event.target as HTMLInputElement).value;
  }

  @action
  updateNewType(event: Event): void {
    this.newType = (event.target as HTMLSelectElement).value;
  }

  @action
  updateNewTarget(event: Event): void {
    this.newTarget = (event.target as HTMLInputElement).value;
  }

  @action
  updateEditType(event: Event): void {
    this.editType = (event.target as HTMLSelectElement).value;
  }

  @action
  updateEditTarget(event: Event): void {
    this.editTarget = (event.target as HTMLInputElement).value;
  }

  @action
  async createSubdomain(event: Event): Promise<void> {
    event.preventDefault();
    if (this.saving) {
      return;
    }
    this.saving = true;
    this.errorMessage = null;
    this.noticeMessage = null;
    try {
      await ajax("/jtech-subdomains", {
        type: "POST",
        data: {
          label: this.newLabel,
          record_type: this.newType,
          target: this.newTarget,
        },
      });
      this.newLabel = "";
      this.newTarget = "";
      this.noticeMessage = i18n("member_subdomains.saved");
      await this.load();
    } catch (error) {
      this.errorMessage = extractError(error, i18n("generic_error"));
    } finally {
      this.saving = false;
    }
  }

  @action
  startEdit(row: SubdomainRow): void {
    this.editingId = row.id;
    this.editType = row.record_type;
    this.editTarget = row.target;
    this.errorMessage = null;
    this.noticeMessage = null;
  }

  @action
  cancelEdit(): void {
    this.editingId = null;
  }

  @action
  async saveEdit(row: SubdomainRow): Promise<void> {
    if (this.saving) {
      return;
    }
    this.saving = true;
    this.errorMessage = null;
    this.noticeMessage = null;
    try {
      await ajax(`/jtech-subdomains/${row.id}`, {
        type: "PUT",
        data: {
          record_type: this.editType,
          target: this.editTarget,
        },
      });
      this.editingId = null;
      this.noticeMessage = i18n("member_subdomains.saved");
      await this.load();
    } catch (error) {
      this.errorMessage = extractError(error, i18n("generic_error"));
    } finally {
      this.saving = false;
    }
  }

  @action
  confirmDelete(row: SubdomainRow, isRevoke: boolean): void {
    const message = isRevoke
      ? i18n("member_subdomains.revoke_confirm", {
          label: row.label,
          username: row.username ?? "",
        })
      : i18n("member_subdomains.delete_confirm", { label: row.label });

    this.dialog.yesNoConfirm({
      message,
      didConfirm: async () => {
        this.saving = true;
        this.errorMessage = null;
        this.noticeMessage = null;
        try {
          await ajax(`/jtech-subdomains/${row.id}`, { type: "DELETE" });
          if (this.editingId === row.id) {
            this.editingId = null;
          }
          this.noticeMessage = i18n("member_subdomains.deleted");
          await this.load();
        } catch (error) {
          popupAjaxError(error);
        } finally {
          this.saving = false;
        }
      },
    });
  }

  <template>
    <div class="member-subdomains">
      <header class="member-subdomains__header">
        <h1>{{i18n "member_subdomains.heading"}}</h1>
        {{#if this.data.staff_only}}
          <span class="member-subdomains__badge">{{i18n
              "member_subdomains.staff_only_notice"
            }}</span>
        {{/if}}
      </header>

      {{#if this.errorMessage}}
        <div class="alert alert-error">{{this.errorMessage}}</div>
      {{/if}}

      {{#if this.noticeMessage}}
        <div class="alert alert-success">{{this.noticeMessage}}</div>
      {{/if}}

      {{#if this.loading}}
        <div class="spinner"></div>
      {{else if this.data}}
        {{#if this.data.domains.length}}
          <p class="member-subdomains__domains">
            <strong>{{i18n "member_subdomains.domains_label"}}:</strong>
            {{#each this.data.domains as |domain|}}
              <code class="member-subdomains__domain">*.{{domain}}</code>
            {{/each}}
          </p>
        {{/if}}

        {{#if this.data.configured}}
          {{#if this.data.eligible}}
            <section class="member-subdomains__section">
              <h2>{{i18n "member_subdomains.claim_heading"}}</h2>
              {{#if this.canClaimMore}}
                <form
                  class="member-subdomains__form"
                  {{on "submit" this.createSubdomain}}
                >
                  <label
                    class="member-subdomains__field member-subdomains__field--label"
                  >
                    <span>{{i18n "member_subdomains.label"}}</span>
                    <input
                      disabled={{this.saving}}
                      placeholder={{i18n "member_subdomains.label_placeholder"}}
                      required
                      type="text"
                      value={{this.newLabel}}
                      {{on "input" this.updateNewLabel}}
                    />
                  </label>

                  <label
                    class="member-subdomains__field member-subdomains__field--type"
                  >
                    <span>{{i18n "member_subdomains.record_type"}}</span>
                    <select
                      disabled={{this.saving}}
                      {{on "change" this.updateNewType}}
                    >
                      {{#each this.data.allowed_types as |recordType|}}
                        <option
                          selected={{eq this.newType recordType}}
                          value={{recordType}}
                        >{{recordType}}</option>
                      {{/each}}
                    </select>
                  </label>

                  <label
                    class="member-subdomains__field member-subdomains__field--target"
                  >
                    <span>{{i18n "member_subdomains.target"}}</span>
                    <input
                      disabled={{this.saving}}
                      placeholder={{this.newTargetPlaceholder}}
                      required
                      type="text"
                      value={{this.newTarget}}
                      {{on "input" this.updateNewTarget}}
                    />
                  </label>

                  <DButton
                    class="btn-primary member-subdomains__submit"
                    @disabled={{this.saving}}
                    @label="member_subdomains.claim"
                    @type="submit"
                  />
                </form>
                {{#if (eq this.newType "CNAME")}}
                  <p class="member-subdomains__hint">{{i18n
                      "member_subdomains.cname_https_hint"
                    }}</p>
                {{/if}}
              {{else}}
                <p class="member-subdomains__empty">{{i18n
                    "member_subdomains.limit_reached"
                    max=this.data.max_per_user
                  }}</p>
              {{/if}}
            </section>

            <section class="member-subdomains__section">
              <h2>{{i18n "member_subdomains.your_subdomains"}}</h2>
              {{#if this.data.subdomains.length}}
                <ul class="member-subdomains__list">
                  {{#each this.data.subdomains as |row|}}
                    <li class="member-subdomains__item">
                      <div class="member-subdomains__fqdns">
                        {{#each row.fqdns as |fqdn|}}
                          <code>{{fqdn}}</code>
                        {{/each}}
                      </div>

                      {{#if (eq this.editingId row.id)}}
                        <div class="member-subdomains__edit">
                          <select
                            class="member-subdomains__edit-type"
                            disabled={{this.saving}}
                            {{on "change" this.updateEditType}}
                          >
                            {{#each this.data.allowed_types as |recordType|}}
                              <option
                                selected={{eq this.editType recordType}}
                                value={{recordType}}
                              >{{recordType}}</option>
                            {{/each}}
                          </select>
                          <input
                            class="member-subdomains__edit-target"
                            disabled={{this.saving}}
                            type="text"
                            value={{this.editTarget}}
                            {{on "input" this.updateEditTarget}}
                          />
                          <div class="member-subdomains__edit-actions">
                            <DButton
                              class="btn-primary btn-small"
                              @action={{fn this.saveEdit row}}
                              @disabled={{this.saving}}
                              @label="member_subdomains.save"
                            />
                            <DButton
                              class="btn-flat btn-small"
                              @action={{this.cancelEdit}}
                              @disabled={{this.saving}}
                              @label="member_subdomains.cancel"
                            />
                          </div>
                        </div>
                      {{else}}
                        <div class="member-subdomains__meta">
                          <span
                            class="member-subdomains__type"
                          >{{row.record_type}}</span>
                          <code
                            class="member-subdomains__target"
                          >{{row.target}}</code>
                          <div class="member-subdomains__actions">
                            <DButton
                              class="btn-default btn-small"
                              @action={{fn this.startEdit row}}
                              @disabled={{this.saving}}
                              @label="member_subdomains.edit"
                            />
                            <DButton
                              class="btn-danger btn-small"
                              @action={{fn this.confirmDelete row false}}
                              @disabled={{this.saving}}
                              @label="member_subdomains.delete"
                            />
                          </div>
                        </div>
                      {{/if}}
                    </li>
                  {{/each}}
                </ul>
              {{else}}
                <p class="member-subdomains__empty">{{i18n
                    "member_subdomains.empty"
                  }}</p>
              {{/if}}
            </section>
          {{else}}
            <p class="member-subdomains__empty">{{i18n
                "member_subdomains.ineligible"
                min_trust_level=this.data.min_trust_level
              }}</p>
          {{/if}}
        {{else}}
          <p class="member-subdomains__empty">{{i18n
              "member_subdomains.not_configured"
            }}</p>
        {{/if}}

        {{#if this.data.is_staff}}
          <section class="member-subdomains__section">
            <h2>{{i18n "member_subdomains.staff_heading"}}</h2>
            {{#if this.data.all_subdomains.length}}
              <table class="member-subdomains__table">
                <thead>
                  <tr>
                    <th>{{i18n "member_subdomains.label"}}</th>
                    <th>{{i18n "member_subdomains.owner"}}</th>
                    <th>{{i18n "member_subdomains.record_type"}}</th>
                    <th>{{i18n "member_subdomains.target"}}</th>
                    <th>{{i18n "member_subdomains.actions"}}</th>
                  </tr>
                </thead>
                <tbody>
                  {{#each this.data.all_subdomains as |row|}}
                    <tr>
                      <td class="member-subdomains__cell-label">
                        <code>{{row.label}}</code>
                      </td>
                      <td class="member-subdomains__cell-owner">
                        @{{row.username}}
                      </td>
                      <td class="member-subdomains__cell-type">
                        <span
                          class="member-subdomains__type"
                        >{{row.record_type}}</span>
                      </td>
                      <td class="member-subdomains__cell-target">
                        <code>{{row.target}}</code>
                      </td>
                      <td class="member-subdomains__cell-actions">
                        <DButton
                          class="btn-danger btn-small"
                          @action={{fn this.confirmDelete row true}}
                          @disabled={{this.saving}}
                          @label="member_subdomains.revoke"
                        />
                      </td>
                    </tr>
                  {{/each}}
                </tbody>
              </table>
            {{else}}
              <p class="member-subdomains__empty">{{i18n
                  "member_subdomains.staff_empty"
                }}</p>
            {{/if}}
          </section>
        {{/if}}
      {{/if}}
    </div>
  </template>
}
