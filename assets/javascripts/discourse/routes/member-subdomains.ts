import type Transition from "@ember/routing/transition";
import { service } from "@ember/service";
import type User from "discourse/models/user";
import DiscourseRoute from "discourse/routes/discourse";
import { i18n } from "discourse-i18n";

export default class MemberSubdomainsRoute extends DiscourseRoute {
  @service declare currentUser: User | null;

  beforeModel(transition: Transition) {
    if (!this.currentUser) {
      transition.send(false, "showLogin");
    }
  }

  titleToken(): string {
    return i18n("member_subdomains.title");
  }
}
