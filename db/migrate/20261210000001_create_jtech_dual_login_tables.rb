# frozen_string_literal: true

class CreateJtechDualLoginTables < ActiveRecord::Migration[7.2]
  def change
    # Two mirrored rows per pair. The unique user columns limit every account
    # to one pair, and the deferred mirror key makes a half-written pair (or a
    # chain A–B, B–C) impossible at commit.
    create_table :jtech_dual_login_grants do |t|
      t.integer :user_id, null: false
      t.integer :partner_user_id, null: false
      t.integer :granted_by_id
      t.timestamps
    end

    add_index :jtech_dual_login_grants, :user_id, unique: true
    add_index :jtech_dual_login_grants, :partner_user_id, unique: true
    add_index :jtech_dual_login_grants,
              %i[partner_user_id user_id],
              unique: true,
              name: "idx_jtech_dual_login_grants_mirror_key"
    add_index :jtech_dual_login_grants, :granted_by_id
    add_foreign_key :jtech_dual_login_grants, :users, column: :user_id, on_delete: :cascade
    add_foreign_key :jtech_dual_login_grants, :users, column: :partner_user_id, on_delete: :cascade
    add_foreign_key :jtech_dual_login_grants, :users, column: :granted_by_id, on_delete: :nullify
    add_check_constraint :jtech_dual_login_grants,
                         "user_id <> partner_user_id",
                         name: "jtech_dual_login_grants_not_self"

    reversible do |dir|
      dir.up { execute <<~SQL }
          ALTER TABLE jtech_dual_login_grants
          ADD CONSTRAINT fk_jtech_dual_login_grants_mirror
          FOREIGN KEY (user_id, partner_user_id)
          REFERENCES jtech_dual_login_grants (partner_user_id, user_id)
          ON DELETE CASCADE
          DEFERRABLE INITIALLY DEFERRED
        SQL
      dir.down { execute <<~SQL }
          ALTER TABLE jtech_dual_login_grants
          DROP CONSTRAINT IF EXISTS fk_jtech_dual_login_grants_mirror
        SQL
    end

    # One row per browser signed in to both accounts. The tokens are core's;
    # deleting either (logout, password change, log out everywhere, expiry)
    # ends or orphans the link through these keys.
    create_table :jtech_dual_login_links do |t|
      t.integer :active_token_id
      t.integer :active_user_id, null: false
      t.integer :dormant_token_id, null: false
      t.integer :dormant_user_id, null: false
      t.datetime :linked_at, null: false
      t.datetime :switched_at
      t.timestamps
    end

    add_index :jtech_dual_login_links, :active_token_id, unique: true
    add_index :jtech_dual_login_links, :dormant_token_id, unique: true
    add_index :jtech_dual_login_links, :active_user_id
    add_index :jtech_dual_login_links, :dormant_user_id
    add_foreign_key :jtech_dual_login_links,
                    :user_auth_tokens,
                    column: :active_token_id,
                    on_delete: :nullify
    add_foreign_key :jtech_dual_login_links,
                    :user_auth_tokens,
                    column: :dormant_token_id,
                    on_delete: :cascade
    add_foreign_key :jtech_dual_login_links, :users, column: :active_user_id, on_delete: :cascade
    add_foreign_key :jtech_dual_login_links, :users, column: :dormant_user_id, on_delete: :cascade
    add_check_constraint :jtech_dual_login_links,
                         "active_user_id <> dormant_user_id",
                         name: "jtech_dual_login_links_two_users"
  end
end
