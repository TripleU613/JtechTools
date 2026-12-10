# frozen_string_literal: true

module ::Jobs
  # Ends every link that existed when dual login was turned off. It never
  # checks whether the feature is on: it only removes access, and it must
  # finish even if the feature was turned back on before it ran. Links made
  # after that (linked_at past `before`) are left alone.
  class DualLoginEndAll < ::Jobs::Base
    def execute(args)
      before = args[:before].present? ? Time.zone.parse(args[:before].to_s) : Time.zone.now
      links = DiscourseDualLogin::Link.where("linked_at <= ?", before).to_a
      DiscourseDualLogin::Ender.end_links!(links, reason: args[:reason].presence || "disabled")
    end
  end
end
