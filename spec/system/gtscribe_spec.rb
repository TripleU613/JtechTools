# frozen_string_literal: true

require "rails_helper"

RSpec.describe "gtscribe dictation" do
  fab!(:user) { Fabricate(:user, trust_level: TrustLevel[1]) }
  fab!(:group)
  fab!(:category)

  before do
    SiteSetting.jtech_enabled = true
    SiteSetting.gtscribe_enabled = true
    SiteSetting.gtscribe_relay_url = "wss://relay.example/gtscribe/ws"
    SiteSetting.gtscribe_allowed_groups = ""
  end

  it "shows the dictation button in the composer toolbar for an allowed user" do
    sign_in(user)
    visit("/latest")
    find("#create-topic").click
    expect(page).to have_css(".d-editor-button-bar .gtscribe-button")
  end

  it "puts the dictation button before the formatting buttons" do
    sign_in(user)
    visit("/latest")
    find("#create-topic").click
    expect(page).to have_css(".d-editor-button-bar .gtscribe-button")
    before_bold = page.evaluate_script(<<~JS)
      (() => {
        const ours = document.querySelector(".d-editor-button-bar .gtscribe-button");
        const bold = document.querySelector(".d-editor-button-bar .bold");
        return !!(ours.compareDocumentPosition(bold) & Node.DOCUMENT_POSITION_FOLLOWING);
      })()
    JS
    expect(before_bold).to eq(true)
  end

  it "hides the dictation button when the user is not in gtscribe_allowed_groups" do
    SiteSetting.gtscribe_allowed_groups = group.id.to_s
    sign_in(user)
    visit("/latest")
    find("#create-topic").click
    expect(page).to have_css(".d-editor-button-bar")
    expect(page).to have_no_css(".d-editor-button-bar .gtscribe-button")
  end

  it "hides the dictation button when the relay URL is blank" do
    SiteSetting.gtscribe_relay_url = ""
    sign_in(user)
    visit("/latest")
    find("#create-topic").click
    expect(page).to have_css(".d-editor-button-bar")
    expect(page).to have_no_css(".d-editor-button-bar .gtscribe-button")
  end
end
