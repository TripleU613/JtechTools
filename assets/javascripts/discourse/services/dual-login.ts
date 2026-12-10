import { tracked } from "@glimmer/tracking";
import Service from "@ember/service";
import { ajax } from "discourse/lib/ajax";
import { popupAjaxError } from "discourse/lib/ajax-error";
import getURL from "discourse/lib/get-url";
import type User from "discourse/models/user";

const BASE = "/jtech-dual-login";

// Written after every switch; other tabs of this browser reload when it
// changes (initializers/dual-login.ts).
export const DUAL_LOGIN_SWITCHED_AT_KEY = "jtech-dual-login-switched-at";

// ── Payloads (lib/discourse_dual_login/presenter.rb) ────────────────────

// An account an admin linked directly to the one in use.
export interface DualLoginAccount {
  id: number;
  username: string;
  name?: string | null;
  avatar_template: string;
  // This browser is signed in to it too, so it can switch to it.
  signed_in: boolean;
}

export interface DualLoginState {
  accounts: DualLoginAccount[];
  // The most accounts this browser holds at once, the one in use included.
  browser_limit: number;
  browser_full: boolean;
}

export type DualLoginCurrentUser = User & {
  id: number;
  username: string;
  jtech_dual_login?: DualLoginState;
};

// What /jtech-dual-login/link answers: core's /session answer.
export interface DualLoginAddResult {
  success?: string;
  error?: string;
  reason?: string;
  totp_enabled?: boolean;
  backup_enabled?: boolean;
  security_key_enabled?: boolean;
  multiple_second_factor_methods?: boolean;
  challenge?: string;
  allowed_credential_ids?: string[];
}

export interface DualLoginAddPayload {
  user_id: number;
  password: string;
  second_factor_token?: string | Record<string, string>;
  second_factor_method?: number;
}

function errorStatus(error: unknown): number | undefined {
  return (error as { jqXHR?: { status?: number } } | null)?.jqXHR?.status;
}

export function readSwitchedAt(): number {
  try {
    return Number(window.localStorage.getItem(DUAL_LOGIN_SWITCHED_AT_KEY)) || 0;
  } catch {
    return 0;
  }
}

// Switching to, adding and removing the accounts this browser holds. The
// server only accepts an account an admin linked directly to the one in use.
export default class DualLoginService extends Service {
  @tracked busy = false;

  async switchTo(userId: number): Promise<void> {
    await this.request("POST", "/switch", { user_id: userId }, () =>
      this.afterSwitch()
    );
  }

  async logOutOf(userId: number): Promise<void> {
    await this.request("DELETE", "/link", { user_id: userId }, () =>
      window.location.reload()
    );
  }

  // Core's login answer comes back as is: the modal handles a wrong
  // password or a second-factor step itself. Thrown errors (rate limits,
  // a revoked link, a full browser) are handled here.
  async addAccount(
    payload: DualLoginAddPayload
  ): Promise<DualLoginAddResult | null> {
    if (this.busy) {
      return null;
    }
    this.busy = true;
    try {
      const result = (await ajax(`${BASE}/link`, {
        type: "POST",
        data: payload,
      })) as DualLoginAddResult;
      if (result?.error) {
        this.busy = false;
      } else {
        this.afterSwitch();
      }
      return result;
    } catch (error) {
      this.busy = false;
      this.handleError(error);
      return null;
    }
  }

  // The browser now holds another account's session: boot again from
  // scratch so the current user, CSRF token and MessageBus all come fresh.
  afterSwitch(): void {
    try {
      window.localStorage.setItem(
        DUAL_LOGIN_SWITCHED_AT_KEY,
        String(Date.now())
      );
    } catch {
      // Storage off: other tabs act as the new account on their next request.
    }
    window.location.href = getURL("/");
  }

  async request(
    type: "POST" | "DELETE",
    path: string,
    data: Record<string, unknown>,
    onSuccess: () => void
  ): Promise<void> {
    if (this.busy) {
      return;
    }
    this.busy = true;
    try {
      await ajax(`${BASE}${path}`, { type, data });
    } catch (error) {
      this.busy = false;
      this.handleError(error);
      return;
    }
    // Stays busy: the page is about to load again.
    onSuccess();
  }

  // 403 or 409: another tab or an admin changed this session. Start over
  // from what the server holds now.
  handleError(error: unknown): void {
    const status = errorStatus(error);
    if (status === 403 || status === 409) {
      window.location.reload();
      return;
    }
    popupAjaxError(error);
  }
}
