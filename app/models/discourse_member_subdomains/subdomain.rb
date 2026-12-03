# frozen_string_literal: true

module ::DiscourseMemberSubdomains
  class Subdomain < ActiveRecord::Base
    self.table_name = "jtech_member_subdomains"

    belongs_to :user

    validates :user_id, presence: true
    validates :label, presence: true, uniqueness: { case_sensitive: false }
    validates :record_type, inclusion: { in: Validator::ALLOWED_TYPES }
    validates :target, presence: true

    def fqdns(domains = DiscourseMemberSubdomains.domains)
      domains.map { |d| "#{label}.#{d.name}" }
    end
  end
end
