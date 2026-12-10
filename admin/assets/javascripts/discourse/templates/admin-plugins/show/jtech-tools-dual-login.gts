import type { TemplateOnlyComponent } from "@ember/component/template-only";
import { array } from "@ember/helper";
import AdminAreaSettings from "discourse/admin/components/admin-area-settings";
import type AdminAreaSettingsBaseController from "discourse/admin/controllers/admin-area-settings-base";
import DualLoginAdmin from "../../../components/dual-login-admin.gts";

// The paired accounts first, then the settings.
const JtechToolsDualLogin: TemplateOnlyComponent<{
  Args: { controller: AdminAreaSettingsBaseController };
}> = <template>
  <DualLoginAdmin />
  <AdminAreaSettings
    @adminSettingsFilterChangedCallback={{@controller.adminSettingsFilterChangedCallback}}
    @categories={{array "jtech_dual_login"}}
    @filter={{@controller.filter}}
    @path="/admin/plugins/jtech-tools/dual-login"
    @showBreadcrumb={{false}}
  />
</template>;

export default JtechToolsDualLogin;
