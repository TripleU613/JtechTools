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

# == Schema Information
#
# Table name: jtech_member_subdomains
#
#  id               :bigint           not null, primary key
#  label            :string(63)       not null
#  provider_records :jsonb            not null
#  record_type      :string(10)       not null
#  target           :string(255)      not null
#  created_at       :datetime         not null
#  updated_at       :datetime         not null
#  user_id          :bigint           not null
#
# Indexes
#
#  idx_jtech_member_subdomains_lower_label   (lower((label)::text)) UNIQUE
#  index_jtech_member_subdomains_on_user_id  (user_id)
#
