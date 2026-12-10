# frozen_string_literal: true

require "rails_helper"

RSpec.describe "Dual login" do
  fab!(:alice) { dual_login_user(:alice) }
  fab!(:bob) { dual_login_user(:bob) }
  fab!(:admin)

  let(:bob_password) { DualLoginSpecHelpers::DUAL_LOGIN_PASSWORDS[:bob] }

  before { enable_dual_login! }

  # /my/ goes to the signed-in account's own page.
  def expect_signed_in_as(user)
    visit "/my/preferences/account"
    expect(page).to have_current_path("/u/#{user.username}/preferences/account")
  end

  it "lets an admin pair two accounts and unpair them" do
    sign_in(admin)
    visit "/admin/plugins/jtech-tools/dual-login"
    expect(page).to have_css(".dual-login-admin")
    expect(page).to have_no_css(".dual-login-admin__pair-row")

    pair!(alice, bob, by: admin)
    page.refresh

    row = find(".dual-login-admin__pair-row")
    expect(row).to have_link("@#{alice.username}")
    expect(row).to have_link("@#{bob.username}")

    row.find(".dual-login-admin__unpair").click
    find(".dialog-footer .btn-primary").click

    expect(page).to have_no_css(".dual-login-admin__pair-row")
    expect(DiscourseDualLogin::Grant.count).to eq(0)
  end

  it "adds the paired account with its password, then switches back from the user menu" do
    pair!(alice, bob)
    sign_in(alice)

    visit "/u/#{alice.username}/preferences/account"
    find(".dual-login-preferences__add").click

    within(".dual-login-add-modal") do
      expect(page).to have_content("@#{bob.username}")
      find(".dual-login-add__password").fill_in(with: "wrong-password-123")
      find(".dual-login-add__submit").click
      expect(page).to have_css(".alert-error")

      find(".dual-login-add__password").fill_in(with: bob_password)
      find(".dual-login-add__submit").click
    end

    expect(page).to have_css("#current-user")
    expect(page).to have_no_css(".dual-login-add-modal")
    expect_signed_in_as(bob)

    find("#toggle-current-user").click
    find(".user-menu .dual-login-switch").click

    expect(page).to have_no_css(".user-menu")
    expect_signed_in_as(alice)
    expect(page).to have_css(
      ".dual-login-preferences",
      text: "Signed in to @#{bob.username} in this browser",
    )
  end

  it "shows nothing to a user without a pair" do
    sign_in(alice)
    visit "/u/#{alice.username}/preferences/account"
    expect(page).to have_css(".user-preferences")
    expect(page).to have_no_css(".dual-login-preferences")

    find("#toggle-current-user").click
    expect(page).to have_css(".user-menu")
    expect(page).to have_no_css(".dual-login-switch")
  end
end
