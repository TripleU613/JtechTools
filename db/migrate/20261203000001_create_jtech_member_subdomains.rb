# frozen_string_literal: true

class CreateJtechMemberSubdomains < ActiveRecord::Migration[7.1]
  def change
    create_table :jtech_member_subdomains do |t|
      t.bigint :user_id, null: false
      t.string :label, null: false, limit: 63
      t.string :record_type, null: false, limit: 10
      t.string :target, null: false, limit: 255
      t.jsonb :provider_records, null: false, default: {}
      t.timestamps
    end

    add_index :jtech_member_subdomains, :user_id
    add_index :jtech_member_subdomains,
              "LOWER(label)",
              unique: true,
              name: "idx_jtech_member_subdomains_lower_label"
  end
end
