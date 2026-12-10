# frozen_string_literal: true

require "rails_helper"
require_relative "../../db/migrate/20261210000002_allow_several_dual_login_links"

RSpec.describe AllowSeveralDualLoginLinks, type: :request do
  fab!(:alice) { dual_login_user(:alice) }
  fab!(:bob) { dual_login_user(:bob) }
  fab!(:carol) { dual_login_user(:carol) }

  def index_names(table)
    ActiveRecord::Base.connection.indexes(table).map(&:name)
  end

  before { enable_dual_login! }

  it "keeps a pair and a browser signed in to both from before, as one link" do
    described_class.new.down
    expect(index_names(:jtech_dual_login_grants)).to include(
      "index_jtech_dual_login_grants_on_user_id",
    )

    # A pair and a linked browser as the first version wrote them.
    pair!(alice, bob)
    sign_in_and_link(alice, bob, dual_login_password(:bob))
    link = DiscourseDualLogin::Link.sole

    # Flush the deferred mirror FK triggers queued by pair! inside this
    # example's transaction so Postgres allows CREATE INDEX on grants.
    conn = ActiveRecord::Base.connection
    conn.execute("SET CONSTRAINTS fk_jtech_dual_login_grants_mirror IMMEDIATE")
    conn.execute("SET CONSTRAINTS fk_jtech_dual_login_grants_mirror DEFERRED")

    described_class.new.up

    expect(index_names(:jtech_dual_login_grants)).not_to include(
      "index_jtech_dual_login_grants_on_user_id",
      "index_jtech_dual_login_grants_on_partner_user_id",
    )
    expect(index_names(:jtech_dual_login_links)).not_to include(
      "index_jtech_dual_login_links_on_active_token_id",
    )
    expect(DiscourseDualLogin::Grant.linked_ids(alice.id)).to eq([bob.id])
    expect(DiscourseDualLogin::Link.sole.id).to eq(link.id)

    switch_to(alice.id)
    expect(response.status).to eq(200)
    expect(current_user_id).to eq(alice.id)
    switch_to(bob.id)
    expect(response.status).to eq(200)
    expect(current_user_id).to eq(bob.id)

    # And the account can now take a second link.
    pair!(alice, carol)
    expect(DiscourseDualLogin::Grant.linked_ids(alice.id)).to contain_exactly(bob.id, carol.id)
  end

  it "keeps the same two accounts from being linked twice" do
    pair!(alice, bob)
    expect {
      DiscourseDualLogin::Grant.insert_all!(
        [
          {
            user_id: alice.id,
            partner_user_id: bob.id,
            created_at: Time.zone.now,
            updated_at: Time.zone.now,
          },
        ],
      )
    }.to raise_error(ActiveRecord::RecordNotUnique)
  end
end
