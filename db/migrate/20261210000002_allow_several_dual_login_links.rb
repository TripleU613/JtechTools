# frozen_string_literal: true

# An account can now be linked to several others, and a browser can hold
# several accounts. Only indexes change, so every pair already granted is now
# one link and every browser already signed in to both accounts keeps
# switching, with no data to move.
class AllowSeveralDualLoginLinks < ActiveRecord::Migration[7.2]
  def up
    # These made an account part of one pair only. The unique (user_id,
    # partner_user_id) key and the deferred mirror key from the first
    # migration still keep each unordered pair of accounts to exactly two
    # mirrored rows.
    remove_index :jtech_dual_login_grants,
                 name: "index_jtech_dual_login_grants_on_user_id",
                 if_exists: true
    remove_index :jtech_dual_login_grants,
                 name: "index_jtech_dual_login_grants_on_partner_user_id",
                 if_exists: true
    add_index :jtech_dual_login_grants,
              %i[user_id partner_user_id],
              unique: true,
              name: "idx_jtech_dual_login_grants_pair",
              if_not_exists: true

    # One row per account a browser holds besides the one in use, all sharing
    # the browser's cookie token. A browser holds each account once.
    remove_index :jtech_dual_login_links,
                 name: "index_jtech_dual_login_links_on_active_token_id",
                 if_exists: true
    add_index :jtech_dual_login_links,
              %i[active_token_id dormant_user_id],
              unique: true,
              name: "idx_jtech_dual_login_links_browser_account",
              if_not_exists: true
  end

  # Fails while any account has more than one link or any browser holds more
  # than two accounts: unlink those first.
  def down
    remove_index :jtech_dual_login_links,
                 name: "idx_jtech_dual_login_links_browser_account",
                 if_exists: true
    add_index :jtech_dual_login_links, :active_token_id, unique: true

    remove_index :jtech_dual_login_grants, name: "idx_jtech_dual_login_grants_pair", if_exists: true
    add_index :jtech_dual_login_grants, :user_id, unique: true
    add_index :jtech_dual_login_grants, :partner_user_id, unique: true
  end
end
