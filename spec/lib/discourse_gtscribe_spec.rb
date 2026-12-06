# frozen_string_literal: true

require "rails_helper"

RSpec.describe DiscourseGtscribe do
  fab!(:user)
  fab!(:group)

  before do
    SiteSetting.jtech_enabled = true
    SiteSetting.gtscribe_enabled = true
    SiteSetting.gtscribe_relay_url = "wss://relay.example/gtscribe/ws"
    SiteSetting.gtscribe_allowed_groups = ""
  end

  describe ".enabled?" do
    it "is true only when both jtech_enabled and gtscribe_enabled are on" do
      expect(described_class.enabled?).to eq(true)

      SiteSetting.gtscribe_enabled = false
      expect(described_class.enabled?).to eq(false)

      SiteSetting.gtscribe_enabled = true
      SiteSetting.jtech_enabled = false
      expect(described_class.enabled?).to eq(false)
    end
  end

  describe ".allowed_for?" do
    it "denies anonymous users and blank relay URLs" do
      expect(described_class.allowed_for?(nil)).to eq(false)

      SiteSetting.gtscribe_relay_url = "   "
      expect(described_class.allowed_for?(user)).to eq(false)
    end

    it "allows any logged-in user when allowed_groups is blank" do
      expect(described_class.allowed_for?(user)).to eq(true)
    end

    it "restricts access to members of gtscribe_allowed_groups when set" do
      SiteSetting.gtscribe_allowed_groups = group.id.to_s
      expect(described_class.allowed_for?(user)).to eq(false)

      group.add(user)
      expect(described_class.allowed_for?(user.reload)).to eq(true)
    end
  end
end
