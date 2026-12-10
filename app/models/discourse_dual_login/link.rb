# frozen_string_literal: true

module ::DiscourseDualLogin
  # One browser signed in to both accounts of a pair. The browser's cookie
  # holds the active token; the dormant token belongs to the other account and
  # its secret was never given to anyone, so it can't sign a request in.
  class Link < ActiveRecord::Base
    self.table_name = "jtech_dual_login_links"

    belongs_to :active_token, class_name: "UserAuthToken", optional: true
    belongs_to :dormant_token, class_name: "UserAuthToken"
    belongs_to :active_user, class_name: "User"
    belongs_to :dormant_user, class_name: "User"

    scope :for_pair,
          ->(a_id, b_id) { where(active_user_id: [a_id, b_id], dormant_user_id: [a_id, b_id]) }

    # A link that can still be switched: its dormant token is one core still
    # accepts. Like any login, it lasts core's maximum_session_age; each
    # switch issues a fresh one, so the clock restarts whenever the person
    # leaves that account.
    scope :usable, -> { where(dormant_token_id: UserAuthToken.unexpired.select(:id)) }
  end
end

# == Schema Information
#
# Table name: jtech_dual_login_links
#
#  id               :bigint           not null, primary key
#  active_token_id  :integer
#  active_user_id   :integer          not null
#  dormant_token_id :integer          not null
#  dormant_user_id  :integer          not null
#  linked_at        :datetime         not null
#  switched_at      :datetime
#  created_at       :datetime         not null
#  updated_at       :datetime         not null
#
# Indexes
#
#  index_jtech_dual_login_links_on_active_token_id   (active_token_id) UNIQUE
#  index_jtech_dual_login_links_on_active_user_id    (active_user_id)
#  index_jtech_dual_login_links_on_dormant_token_id  (dormant_token_id) UNIQUE
#  index_jtech_dual_login_links_on_dormant_user_id   (dormant_user_id)
#
