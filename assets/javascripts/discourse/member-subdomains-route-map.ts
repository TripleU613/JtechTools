import type { DSL } from "@ember/routing/lib/dsl";

export default function (this: DSL) {
  this.route("member-subdomains", { path: "/subdomains" });
}
