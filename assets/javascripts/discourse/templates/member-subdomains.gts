import type { TemplateOnlyComponent } from "@ember/component/template-only";
import RouteTemplate from "ember-route-template";
import MemberSubdomainsPage from "../components/member-subdomains-page.gts";

const MemberSubdomainsTemplate: TemplateOnlyComponent = <template>
  <MemberSubdomainsPage />
</template>;

export default RouteTemplate(MemberSubdomainsTemplate);
