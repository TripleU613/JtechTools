import type Owner from "@ember/owner";
import { withPluginApi } from "discourse/lib/plugin-api";
import type BaseCommunitySectionLink from "discourse/lib/sidebar/base-community-section-link";
import { i18n } from "discourse-i18n";

interface SubdomainsSiteSettings {
  jtech_enabled?: boolean;
  member_subdomains_enabled?: boolean;
  member_subdomains_staff_only?: boolean;
  member_subdomains_min_trust_level?: number;
}

interface SubdomainsUser {
  staff?: boolean;
  trust_level?: number;
}

export default {
  name: "jtech-member-subdomains",

  initialize(container: Owner) {
    const siteSettings = container.lookup(
      "service:site-settings"
    ) as SubdomainsSiteSettings;
    if (
      !siteSettings.jtech_enabled ||
      !siteSettings.member_subdomains_enabled
    ) {
      return;
    }

    const currentUser = container.lookup(
      "service:current-user"
    ) as SubdomainsUser | null;
    if (!currentUser) {
      return;
    }

    if (siteSettings.member_subdomains_staff_only && !currentUser.staff) {
      return;
    }

    const minTl = siteSettings.member_subdomains_min_trust_level ?? 1;
    if (!currentUser.staff && (currentUser.trust_level ?? 0) < minTl) {
      return;
    }

    withPluginApi((api) => {
      api.addCommunitySectionLink(
        (BaseSectionLink: typeof BaseCommunitySectionLink) => {
          return class MemberSubdomainsSectionLink extends BaseSectionLink {
            get name() {
              return "member-subdomains";
            }

            get route() {
              return "member-subdomains";
            }

            get title() {
              return i18n("member_subdomains.sidebar.title");
            }

            get text() {
              return i18n("member_subdomains.sidebar.text");
            }

            get defaultPrefixValue() {
              return "globe";
            }
          };
        },
        true
      );
    });
  },
};
