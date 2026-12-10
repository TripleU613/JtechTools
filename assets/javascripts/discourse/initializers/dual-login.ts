import type Owner from "@ember/owner";
import {
  DUAL_LOGIN_SWITCHED_AT_KEY,
  type DualLoginCurrentUser,
  readSwitchedAt,
} from "../services/dual-login.ts";

let onStorage: ((event: StorageEvent) => void) | null = null;
let onPageShow: ((event: PageTransitionEvent) => void) | null = null;

// After a switch in one tab, every other tab of this browser holds a page
// for the account it no longer is: reload them. A tab restored from the
// back-forward cache missed the storage event, so it checks on show.
export default {
  name: "jtech-dual-login",

  initialize(owner: Owner) {
    const currentUser = owner.lookup(
      "service:current-user"
    ) as DualLoginCurrentUser | null;
    if (!currentUser?.jtech_dual_login) {
      return;
    }

    const bootedAt = Date.now();

    onStorage = (event: StorageEvent) => {
      if (event.key === DUAL_LOGIN_SWITCHED_AT_KEY && event.newValue) {
        window.location.reload();
      }
    };
    onPageShow = (event: PageTransitionEvent) => {
      if (event.persisted && readSwitchedAt() > bootedAt) {
        window.location.reload();
      }
    };

    window.addEventListener("storage", onStorage);
    window.addEventListener("pageshow", onPageShow);
  },

  teardown() {
    if (onStorage) {
      window.removeEventListener("storage", onStorage);
      onStorage = null;
    }
    if (onPageShow) {
      window.removeEventListener("pageshow", onPageShow);
      onPageShow = null;
    }
  },
};
