# frozen_string_literal: true

module ::DiscourseDualLogin
  # One account a browser holds besides the one it is using. Every row of a
  # browser shares its cookie token (active_token_id) and the account in use;
  # the dormant token belongs to the held account and its secret was never
  # given to anyone, so it can't sign a request in.
  class Link < ActiveRecord::Base
    self.table_name = "jtech_dual_login_links"

    belongs_to :active_token, class_name: "UserAuthToken", optional: true
    belongs_to :dormant_token, class_name: "UserAuthToken"
    belongs_to :active_user, class_name: "User"
    belongs_to :dormant_user, class_name: "User"

    scope :for_pair,
          ->(a_id, b_id) { where(active_user_id: [a_id, b_id], dormant_user_id: [a_id, b_id]) }

    # Every row of each browser that holds one of these accounts, in use or
    # not, and rows already cut off from their browser by a log-out.
    scope :browsers_holding,
          ->(user_ids) do
            ids = Array(user_ids)
            touching = where(active_user_id: ids).or(where(dormant_user_id: ids))
            where(
              active_token_id: touching.where.not(active_token_id: nil).select(:active_token_id),
            ).or(touching.where(active_token_id: nil))
          end

    # A row whose account can still be switched to: its dormant token is one
    # core still accepts. Like any login, it lasts core's
    # maximum_session_age; each switch issues a fresh one, so the clock
    # restarts whenever the person leaves that account.
    scope :usable, -> { where(dormant_token_id: UserAuthToken.unexpired.select(:id)) }
  end
end

# == Schema Information
#
# Table name: jtech_dual_login_links
#
#  id               :bigint           not null, primary key
#  linked_at        :datetime         not null
#  switched_at      :datetime
#  created_at       :datetime         not null
#  updated_at       :datetime         not null
#  active_token_id  :integer
#  active_user_id   :integer          not null
#  dormant_token_id :integer          not null
#  dormant_user_id  :integer          not null
#
# Indexes
#
#  idx_jtech_dual_login_links_browser_account        (active_token_id,dormant_user_id) UNIQUE
#  index_jtech_dual_login_links_on_active_user_id    (active_user_id)
#  index_jtech_dual_login_links_on_dormant_token_id  (dormant_token_id) UNIQUE
#  index_jtech_dual_login_links_on_dormant_user_id   (dormant_user_id)
#
# Foreign Keys
#
#  fk_rails_...  (active_token_id => user_auth_tokens.id) ON DELETE => nullify
#  fk_rails_...  (active_user_id => users.id) ON DELETE => cascade
#  fk_rails_...  (dormant_token_id => user_auth_tokens.id) ON DELETE => cascade
#  fk_rails_...  (dormant_user_id => users.id) ON DELETE => cascade
#
