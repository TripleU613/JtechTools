# frozen_string_literal: true

require "rails_helper"

# Visual captures of the mod-note + whisper-bump behaviors so a reviewer
# can eyeball each from CI without spinning up a local Discourse. PNGs
# are written into `tmp/capybara/feature_screenshots/` and picked up by
# the `feature-screenshots.yml` workflow's `actions/upload-artifact@v6`
# step (`if: always()` — uploaded regardless of pass/fail).
#
# Scope: this spec is intentionally focused on the features actively
# under development (mod-note anchor + per-reply fan-out, audience-aware
# whisper bumping). Earlier broad-coverage scenarios were trimmed so the
# CI artifact stays small and every shot has a clear reviewer purpose.
RSpec.describe "Feature screenshots" do
  fab!(:admin) { Fabricate(:admin, username: "screen_admin") }
  fab!(:moderator) { Fabricate(:moderator, username: "screen_mod") }
  fab!(:other_moderator, :moderator) { Fabricate(:moderator, username: "screen_other_mod") }
  fab!(:author, :user) { Fabricate(:user, username: "screen_author") }
  fab!(:audience_user, :user) { Fabricate(:user, username: "screen_audience") }
  fab!(:stranger, :user) { Fabricate(:user, username: "screen_stranger") }
  fab!(:category)

  let(:targets_field) { DiscourseModCategories::POST_WHISPER_TARGETS_FIELD }
  let(:participants_field) { DiscourseModCategories::TOPIC_WHISPER_PARTICIPANTS_FIELD }

  before do
    SiteSetting.mod_categories_enabled = true
    SiteSetting.mod_whisper_enabled = true
    SiteSetting.min_post_length = 5
    SiteSetting.body_min_entropy = 1
    SiteSetting.auto_silence_fast_typers_on_first_post = false
    Group.refresh_automatic_groups!
    SiteSetting.approve_unless_allowed_groups = Group::AUTO_GROUPS[:trust_level_0].to_s

    FileUtils.mkdir_p(File.join(Rails.root, "tmp/capybara/feature_screenshots"))
  end

  def shot(name)
    begin
      Timeout.timeout(8) do
        sleep 0.1 until page.evaluate_script("Array.from(document.images).every((i) => i.complete)")
      end
    rescue Timeout::Error
      # Capture anyway rather than failing on a slow image.
    end
    path = File.join(Rails.root, "tmp/capybara/feature_screenshots/#{name}.png")
    page.save_screenshot(path)
  end

  # Seeds a topic with a moderator note (default bottom placement) and
  # optional staff replies. Returns the saved topic.
  def seed_topic_with_note(title:, note:, position: "bottom", replies: [], filler_posts: 0)
    topic = Fabricate(:topic, category: category, title: title)
    Fabricate(:post, topic: topic, user: author, raw: "OP body for #{title}.")
    filler_posts.times do |i|
      Fabricate(
        :post,
        topic: topic,
        user: author,
        raw: "Filler reply ##{i + 1} keeping the thread long.",
      )
    end
    topic.custom_fields["mod_topic_private_note"] = note
    topic.custom_fields["mod_topic_private_note_user_id"] = moderator.id
    topic.custom_fields["mod_topic_private_note_position"] = position
    topic.custom_fields["mod_topic_private_note_created_at"] = 30.minutes.ago.iso8601
    topic.custom_fields["mod_topic_private_note_activity_at"] = Time.zone.now.iso8601
    topic.custom_fields["mod_topic_private_note_replies"] = replies if replies.any?
    topic.save_custom_fields(true)
    topic
  end

  # Builds a single mod-note bell notification of either kind ("note" or
  # "reply"), pointing at the topic's note section or a specific reply.
  def fab_mod_note_notification(user:, topic:, kind: "note", reply_id: nil, excerpt: nil)
    anchor = kind == "reply" ? "#mod-private-note-reply-#{reply_id}" : "#mod-private-note"
    Notification.create!(
      notification_type: Notification.types[:custom],
      user_id: user.id,
      topic_id: topic.id,
      post_number: topic.reload.highest_post_number,
      high_priority: true,
      data: {
        topic_title: topic.title,
        display_username: moderator.username,
        mod_note: true,
        mod_note_kind: kind,
        reply_id: reply_id,
        excerpt: excerpt || topic.custom_fields["mod_topic_private_note"].to_s,
        url: "#{topic.relative_url}/#{topic.highest_post_number}#{anchor}",
        message:
          (
            if kind == "reply"
              "discourse_mod_categories.note_reply_notification"
            else
              "discourse_mod_categories.note_notification"
            end
          ),
        title:
          (
            if kind == "reply"
              "discourse_mod_categories.note_reply_notification_title"
            else
              "discourse_mod_categories.note_notification_title"
            end
          ),
      }.to_json,
    )
  end

  # ──────────────────────────────────────────────────────────────────────
  # Mod-note rendering on a topic page (renumbered "7-10" so the file
  # filenames line up with reviewer expectations).
  # ──────────────────────────────────────────────────────────────────────

  it "7. captures the mod-private-note rendered ABOVE the post stream (top placement)" do
    topic =
      seed_topic_with_note(
        title: "Mod note top placement demo",
        note: "Pinned at the top so staff see it before posts.",
        position: "top",
      )

    sign_in(moderator)
    visit("/t/#{topic.slug}/#{topic.id}")
    expect(page).to have_css(".mod-private-note", wait: 15)
    shot("07_mod_note_top_placement")
  end

  it "8. captures a mod-note thread with multiple staff replies" do
    topic =
      seed_topic_with_note(
        title: "Mod note reply thread demo",
        note: "Triage starts here.",
        replies: [
          {
            "id" => "demo-rep-001",
            "user_id" => moderator.id,
            "raw" => "I'll DM the user and ask for context.",
            "created_at" => 90.minutes.ago.iso8601,
          },
          {
            "id" => "demo-rep-002",
            "user_id" => other_moderator.id,
            "raw" => "Sounds good — watching the next reply.",
            "created_at" => 60.minutes.ago.iso8601,
          },
          {
            "id" => "demo-rep-003",
            "user_id" => admin.id,
            "raw" => "Resolved on my end, closing the loop.",
            "created_at" => 30.minutes.ago.iso8601,
          },
        ],
      )

    sign_in(moderator)
    visit("/t/#{topic.slug}/#{topic.id}")
    expect(page).to have_css(".mod-private-note-reply", count: 3, wait: 15)
    shot("08_mod_note_thread_with_replies")
  end

  it "9. captures the user-menu shield tab listing notes from multiple topics" do
    # Titles must be >= min_topic_title_length (15 by default) or
    # Fabricate(:topic, ...) raises ActiveRecord::RecordInvalid before
    # the test ever hits the browser — the blank-page failure shot in
    # the previous CI run was Capybara capturing about:blank because no
    # `visit` had happened yet.
    3.times do |i|
      seed_topic_with_note(
        title: "Triage topic #{i + 1} needs follow-up",
        note: "Triage note #{i + 1} — needs follow-up.",
      )
    end

    sign_in(admin)
    visit("/")
    expect(page).to have_css(".d-header", wait: 15)
    find(".header-dropdown-toggle.current-user button", match: :first).click
    # Discourse core renders `id="user-menu-button-<tab.id>"` on every
    # registered user-menu tab button — matches the proven pattern from
    # moderator_messages_spec.rb and gallery_expansion_spec.rb.
    expect(page).to have_css("#user-menu-button-discourse-mod-notes", wait: 15)
    find("#user-menu-button-discourse-mod-notes").click
    expect(page).to have_css(".mod-notes-panel .mod-notes-item", minimum: 3, wait: 15)
    sleep 0.3
    shot("09_shield_tab_with_multiple_notes")
  end

  it "10. captures a bell reply notification rendering the reply excerpt as description" do
    topic = Fabricate(:topic, category: category, title: "Bell reply excerpt demo")
    Fabricate(:post, topic: topic, user: author, raw: "OP for bell reply excerpt demo.")
    fab_mod_note_notification(
      user: admin,
      topic: topic,
      kind: "reply",
      reply_id: "bell-excerpt-001",
      excerpt:
        "Following up on the abuse report — please look at the new screenshot the user uploaded.",
    )

    sign_in(admin)
    visit("/")
    expect(page).to have_css(".d-header", wait: 15)
    find(".header-dropdown-toggle.current-user button", match: :first).click
    expect(page).to have_css(".notification.custom", wait: 10)
    sleep 0.3
    shot("10_bell_reply_notification_shows_excerpt")
  end

  # ──────────────────────────────────────────────────────────────────────
  # Bell-notification click-through (renumbered "11-12").
  # ──────────────────────────────────────────────────────────────────────

  it "11. captures stacked per-reply mod-note notifications in the bell" do
    topic = seed_topic_with_note(title: "Stacked replies demo", note: "Please review this thread.")

    %w[r-aaaa r-bbbb r-cccc].each_with_index do |reply_id, index|
      fab_mod_note_notification(
        user: admin,
        topic: topic,
        kind: "reply",
        reply_id: reply_id,
        excerpt: ["First reply body.", "Second reply body.", "Third reply body."][index],
      )
    end

    sign_in(admin)
    visit("/")
    expect(page).to have_css(".d-header", wait: 15)
    find(".header-dropdown-toggle.current-user button", match: :first).click
    expect(page).to have_css(".notification.custom", wait: 10)
    sleep 0.5
    shot("11_bell_stacked_reply_notifications")
  end

  it "12. captures a reply notification scrolling into a 15-post thread with bottom mod note" do
    # 15 real posts so the mod-note panel sits well below the initial
    # viewport — clicking the reply notification has to actually scroll,
    # not just land on a single-post topic.
    reply_id = "long-thread-reply-001"
    topic =
      seed_topic_with_note(
        title: "Long thread reply anchor demo",
        note: "Top-level moderator note pinned to the bottom of the long thread.",
        filler_posts: 14,
        replies: [
          {
            "id" => reply_id,
            "user_id" => moderator.id,
            "raw" => "The reply this notification points to — should be the focus on click.",
            "created_at" => 5.minutes.ago.iso8601,
          },
        ],
      )
    fab_mod_note_notification(
      user: admin,
      topic: topic,
      kind: "reply",
      reply_id: reply_id,
      excerpt: "The reply this notification points to.",
    )

    sign_in(admin)
    visit("/")
    expect(page).to have_css(".d-header", wait: 15)
    find(".header-dropdown-toggle.current-user button", match: :first).click
    expect(page).to have_no_css(".user-menu .spinner")
    expect(page).to have_css(".notification.custom", wait: 10)
    attempts = 0
    begin
      find(".notification.custom a", match: :first).click
    rescue StandardError => e
      raise unless e.message.include?("not attached") && (attempts += 1) <= 3
      sleep 0.1
      retry
    end

    expect(page).to have_css("#mod-private-note-reply-#{reply_id}", wait: 15)
    # Give the deferred scrollIntoView (~250ms) plus rendering settle time.
    sleep 1.0
    shot("12_reply_notification_scroll_in_long_thread")
  end

  # ──────────────────────────────────────────────────────────────────────
  # Whispers on /latest: a whisper doesn't bump its topic, so the topic sorts
  # by its last public post for every viewer, audience or not.
  # ──────────────────────────────────────────────────────────────────────

  def seed_audience_aware_bump_scenario
    # Two topics seeded with a clear baseline ordering:
    #   public_topic   bumped 30 min ago (older)
    #   whisper_topic  last public post 1 hour ago, then a whisper 5 min ago
    #                  visible to audience_user only (which doesn't bump it)
    # Non-staff viewers (audience_user and stranger alike) should see
    # public_topic above whisper_topic.
    public_topic = Fabricate(:topic, category: category, title: "Public conversation")
    Fabricate(:post, topic: public_topic, user: author, raw: "Newest *public* post in the list.")
    ::Topic.where(id: public_topic.id).update_all(
      bumped_at: 30.minutes.ago,
      last_posted_at: 30.minutes.ago,
    )

    whisper_topic = Fabricate(:topic, category: category, title: "Topic with whisper at bottom")
    Fabricate(:post, topic: whisper_topic, user: author, raw: "Public OP for whisper topic.")
    Fabricate(:post, topic: whisper_topic, user: author, raw: "Public reply on whisper topic.")
    whisper =
      Fabricate(
        :post,
        topic: whisper_topic,
        user: moderator,
        raw: "Staff-only whisper most recent.",
      )
    whisper.custom_fields[targets_field] = [audience_user.id]
    whisper.save_custom_fields(true)
    whisper_topic.custom_fields[participants_field] = [audience_user.id]

    whisper_topic.save_custom_fields(true)
    whisper_topic.posts.where.not(id: whisper.id).update_all(created_at: 1.hour.ago)
    whisper.update_columns(created_at: 5.minutes.ago)
    DiscourseModCategories::Whisper.refresh_topic_counters(whisper_topic)
    ::Topic.where(id: whisper_topic.id).update_all(bumped_at: 1.hour.ago)

    [whisper_topic, public_topic]
  end

  # Whispers never bump a topic, for their own audience either, so the
  # audience member sees the same order as everyone else.
  it "13. captures /latest for an AUDIENCE member — whisper bump ignored" do
    _whisper_topic, public_topic = seed_audience_aware_bump_scenario

    sign_in(audience_user)
    visit("/latest")
    expect(page).to have_css(".topic-list-item", minimum: 2, wait: 15)
    expect(page).to have_css(
      ".topic-list-item:first-of-type a.title[href*='#{public_topic.slug}']",
      wait: 5,
    )
    shot("13_latest_audience_user_sees_public_topic_first")
  end

  it "14. captures /latest for a NON-AUDIENCE viewer — whispered topic demoted" do
    whisper_topic, public_topic = seed_audience_aware_bump_scenario

    sign_in(stranger)
    visit("/latest")
    expect(page).to have_css(".topic-list-item", minimum: 2, wait: 15)
    # The public_topic should now appear above the whisper_topic — proves
    # the non-audience viewer doesn't see ghost activity from the whisper.
    expect(page).to have_css(
      ".topic-list-item:first-of-type a.title[href*='#{public_topic.slug}']",
      wait: 5,
    )
    shot("14_latest_non_audience_user_sees_public_topic_first")
  end

  # ──────────────────────────────────────────────────────────────────────
  # CSS sanity check: confirm whisper.scss is still loading and styling
  # the whisper banner on a posted whisper. If this shot ever lands
  # unstyled, the same SCSS-pipeline regression that bit us last round
  # is back and any new styles added to whisper.scss are at risk.
  # ──────────────────────────────────────────────────────────────────────

  it "15. captures the whisper banner styling on a posted whisper (CSS sanity)" do
    topic = Fabricate(:topic, category: category, title: "Whisper banner CSS check")
    Fabricate(:post, topic: topic, user: author, raw: "OP body for the visual capture.")
    Fabricate(:post, topic: topic, user: author, raw: "Public reply visible to everyone.")
    whisper = Fabricate(:post, topic: topic, user: moderator, raw: "Mod-only whisper body.")
    whisper.custom_fields[targets_field] = [audience_user.id]
    whisper.save_custom_fields(true)
    topic.custom_fields[participants_field] = [audience_user.id]
    topic.save_custom_fields(true)

    non_whisper_max =
      Post
        .where(topic_id: topic.id, deleted_at: nil)
        .where.not(id: PostCustomField.where(name: targets_field).select(:post_id))
        .maximum(:post_number)
    Topic.where(id: topic.id).update_all(highest_post_number: non_whisper_max) if non_whisper_max

    sign_in(audience_user)
    visit("/t/#{topic.slug}/#{topic.id}")
    expect(page).to have_css(".mod-whisper-banner", wait: 15)
    # If the banner exists but is invisible / unstyled, the screenshot
    # will surface it; the visual sanity check is the whole point.
    sleep 0.3
    shot("15_whisper_banner_css_sanity")
  end

  # ──────────────────────────────────────────────────────────────────────
  # Post-PR-#12 additions: "Viewed by N" avatar pill at the bottom of
  # the mod-note panel + the click-to-open popover with full viewer
  # details (avatar, name, relative-time).
  # ──────────────────────────────────────────────────────────────────────

  # Seeds a panel with prior viewers (other than the signed-in user) so
  # the pill renders multiple avatars on first paint, before the current
  # user's own POST-on-mount lands.
  def seed_panel_with_viewers(topic, viewers)
    topic.custom_fields[DiscourseModCategories::TOPIC_NOTE_VIEWERS_FIELD] = viewers.map do |user|
      {
        "user_id" => user.id,
        "username" => user.username,
        "name" => user.name || user.username,
        "avatar_template" => user.avatar_template,
        "viewed_at" => rand(1..40).minutes.ago.iso8601,
      }
    end
    topic.save_custom_fields(true)
  end

  it "16. captures the mod-note panel with the 'Viewed by' avatar pill" do
    topic =
      seed_topic_with_note(
        title: "Mod note viewers pill demo",
        note: "Pinned at the bottom — staff who view this panel are stacked below.",
      )
    seed_panel_with_viewers(topic, [moderator, other_moderator, author])

    sign_in(admin)
    visit("/t/#{topic.slug}/#{topic.id}")
    expect(page).to have_css(".mod-private-note-viewers-pill", wait: 15)
    # Each prior viewer's avatar + the current user's after the
    # record-on-mount POST resolves.
    expect(page).to have_css(".mod-private-note-viewers-pill-avatar", minimum: 3, wait: 10)
    sleep 0.3
    shot("16_mod_note_viewers_pill_closed")
  end

  it "17. captures the mod-note panel with both replies AND viewer avatars (realistic)" do
    # The realistic case — a thread with multiple staff replies AND a
    # row of viewer avatars at the bottom. This is what the production
    # forum looks like once a mod note has been triaged: 2-3 replies in
    # the conversation, several staff who have laid eyes on it.
    topic =
      seed_topic_with_note(
        title: "Mod note replies + viewers demo",
        note: "Triage on this reported user.",
        replies: [
          {
            "id" => "viewers-rep-001",
            "user_id" => moderator.id,
            "raw" => "DM'd them, asking for context on the original post.",
            "created_at" => 90.minutes.ago.iso8601,
          },
          {
            "id" => "viewers-rep-002",
            "user_id" => other_moderator.id,
            "raw" => "Thanks. I'll watch the next reply they make.",
            "created_at" => 60.minutes.ago.iso8601,
          },
          {
            "id" => "viewers-rep-003",
            "user_id" => admin.id,
            "raw" => "Looks resolved on my end — closing the loop.",
            "created_at" => 25.minutes.ago.iso8601,
          },
        ],
      )
    seed_panel_with_viewers(topic, [moderator, other_moderator, author, audience_user])

    sign_in(admin)
    visit("/t/#{topic.slug}/#{topic.id}")
    expect(page).to have_css(".mod-private-note-reply", count: 3, wait: 15)
    expect(page).to have_css(".mod-private-note-viewers-pill-avatar", minimum: 4, wait: 10)
    sleep 0.3
    shot("17_mod_note_replies_and_viewers_closed")
  end

  it "18. captures the same panel with replies AND the viewers popover open" do
    topic =
      seed_topic_with_note(
        title: "Mod note replies + viewers popover demo",
        note: "Triage on this reported user.",
        replies: [
          {
            "id" => "viewers-rep-a01",
            "user_id" => moderator.id,
            "raw" => "DM'd them, asking for context on the original post.",
            "created_at" => 90.minutes.ago.iso8601,
          },
          {
            "id" => "viewers-rep-a02",
            "user_id" => other_moderator.id,
            "raw" => "Thanks. I'll watch the next reply they make.",
            "created_at" => 60.minutes.ago.iso8601,
          },
          {
            "id" => "viewers-rep-a03",
            "user_id" => admin.id,
            "raw" => "Looks resolved on my end — closing the loop.",
            "created_at" => 25.minutes.ago.iso8601,
          },
        ],
      )
    seed_panel_with_viewers(topic, [moderator, other_moderator, author, audience_user, stranger])

    sign_in(admin)
    visit("/t/#{topic.slug}/#{topic.id}")
    expect(page).to have_css(".mod-private-note-reply", count: 3, wait: 15)
    expect(page).to have_css(".mod-private-note-viewers-pill", wait: 15)
    find(".mod-private-note-viewers-pill").click
    expect(page).to have_css(".mod-private-note-viewers-list-item", minimum: 5, wait: 5)
    sleep 0.3
    shot("18_mod_note_replies_and_viewers_popover_open")
  end

  # ──────────────────────────────────────────────────────────────────────
  # Whisper toggle on edit + non-staff toolbar visibility.
  # Three paired captures around the staff "switch regular → whisper"
  # flow (before / during / after), plus the non-staff confirmation that
  # the eye-button is hidden entirely.
  # ──────────────────────────────────────────────────────────────────────

  it "19. captures the staff edit composer on a regular post — eye button visible" do
    topic = Fabricate(:topic, category: category, title: "Whisper edit toggle demo")
    target_post =
      Fabricate(
        :post,
        topic: topic,
        user: author,
        raw: "Regular public post, about to be toggled to a whisper.",
      )

    sign_in(moderator)
    visit("/t/#{topic.slug}/#{topic.id}")
    expect(page).to have_css(".topic-post", wait: 15)

    # Open the post's edit composer via the "..." menu → pencil icon.
    # Falls back to the keyboard shortcut path if the menu layout shifts
    # across Discourse versions.
    post_article = find("#post_#{target_post.post_number}")
    begin
      post_article.find(".show-more-actions", match: :first).click
    rescue StandardError
      nil
    end
    post_article.find(".edit", match: :first).click

    expect(page).to have_css(".d-editor-input", wait: 15)
    expect(page).to have_css(".d-editor-button-bar button.mod-whisper-target", wait: 10)
    sleep 0.3
    shot("19_staff_edit_composer_eye_button_visible")
  end

  it "20. captures the whisper modal mid-edit with a target selected (the switch)" do
    topic = Fabricate(:topic, category: category, title: "Whisper modal during edit demo")
    Fabricate(
      :post,
      topic: topic,
      user: author,
      raw: "Public post that's getting whispered to a single staff member.",
    )

    sign_in(moderator)
    visit("/t/#{topic.slug}/#{topic.id}")
    expect(page).to have_css(".topic-post", wait: 15)

    # Use the topic-footer "Reply" composer to trigger the SAME toolbar
    # the edit path uses (simpler than navigating the post menu, and the
    # whisper modal is identical either way).
    find("#topic-footer-buttons .create", match: :first).click
    expect(page).to have_css(".d-editor-input", wait: 15)

    find(
      ".d-editor-button-bar button.mod-whisper-target, " \
        ".d-editor-button-bar button[title='" \
        "#{I18n.t("js.discourse_mod_categories.whisper.toolbar_title")}']",
      match: :first,
    ).click

    expect(page).to have_css(".mod-whisper-target-modal", wait: 15)
    shot("20_whisper_modal_during_edit_switch")
  end

  it "21. captures a post rendered as a whisper after the switch is saved" do
    # The end state — what the post looks like once the staff member
    # confirms the modal and the PUT /post/:id/whisper writes the
    # custom_fields. Seeding directly bypasses the modal interaction
    # (covered by scenario 20) so the screenshot captures the rendered
    # outcome reliably without a fragile multi-step Capybara flow.
    topic = Fabricate(:topic, category: category, title: "Post rendered as whisper after save")
    Fabricate(:post, topic: topic, user: author, raw: "Public OP context.")
    whispered =
      Fabricate(
        :post,
        topic: topic,
        user: moderator,
        raw: "This used to be a regular reply — now it's a staff-only whisper.",
      )
    whispered.custom_fields[targets_field] = [audience_user.id]
    whispered.save_custom_fields(true)
    topic.custom_fields[participants_field] = [audience_user.id]
    topic.save_custom_fields(true)
    # Mirror the on(:post_created) rollback so the topic's highest_post
    # also matches the post-save audience-aware state for the viewer.
    non_whisper_max =
      Post
        .where(topic_id: topic.id, deleted_at: nil)
        .where.not(id: PostCustomField.where(name: targets_field).select(:post_id))
        .maximum(:post_number)
    Topic.where(id: topic.id).update_all(highest_post_number: non_whisper_max) if non_whisper_max

    sign_in(audience_user)
    visit("/t/#{topic.slug}/#{topic.id}")
    expect(page).to have_css(".mod-whisper-banner", wait: 15)
    sleep 0.3
    shot("21_post_rendered_as_whisper_after_save")
  end

  it "22. captures the non-staff composer with NO whisper eye button" do
    topic = Fabricate(:topic, category: category, title: "Non-staff has no whisper button")
    Fabricate(
      :post,
      topic: topic,
      user: author,
      raw: "Public reply chain — non-staff users shouldn't see the whisper toggle.",
    )

    sign_in(stranger)
    visit("/t/#{topic.slug}/#{topic.id}")
    expect(page).to have_css(".topic-post", wait: 15)
    find("#topic-footer-buttons .create", match: :first).click
    expect(page).to have_css(".d-editor-input", wait: 15)
    # The button is registered conditionally on staff in
    # mod-whisper.js — non-staff toolbars never get the row.
    expect(page).to have_no_css(".d-editor-button-bar button.mod-whisper-target")
    sleep 0.3
    shot("22_non_staff_composer_no_whisper_button")
  end

  # ──────────────────────────────────────────────────────────────────────
  # Notifications-page Type filter (added by initializers/
  # notifications-type-filter.js) + the mod-notes panel's new "View more"
  # link. Three captures: staff sees the dropdown with the "Moderator
  # notes" option, regular user sees the dropdown WITHOUT it, and staff
  # applying ?type=mod_notes lands on a list scoped to mod-note rows.
  # ──────────────────────────────────────────────────────────────────────

  # Seeds a couple of mod-note custom notifications on the recipient, plus
  # one ordinary "mentioned" notification so the ?type=mod_notes capture
  # has something to filter OUT — the screenshot is only meaningful if the
  # unfiltered view has noise to remove.
  def seed_notifications_for(user, mod_note_count: 2)
    topic = Fabricate(:topic, category: category, title: "Notifications filter seed topic")
    Fabricate(:post, topic: topic, user: author, raw: "OP for the notifications seed.")

    mod_note_count.times do |i|
      fab_mod_note_notification(
        user: user,
        topic: topic,
        kind: "note",
        excerpt: "Mod-note seed ##{i + 1}.",
      )
    end

    Notification.create!(
      notification_type: Notification.types[:mentioned],
      user_id: user.id,
      topic_id: topic.id,
      post_number: 1,
      high_priority: false,
      data: {
        topic_title: topic.title,
        display_username: author.username,
        original_post_id: topic.first_post.id,
        original_post_type: 1,
        original_username: author.username,
        revision_number: nil,
      }.to_json,
    )
  end

  it "23. captures the staff notifications page with the Type filter (mod_notes visible)" do
    seed_notifications_for(admin, mod_note_count: 2)

    sign_in(admin)
    visit("/u/#{admin.username}/notifications")
    expect(page).to have_css(".user-notifications-filter", wait: 15)
    expect(page).to have_css(".notifications-type-filter", wait: 10)
    # The dropdown must contain a "Moderator notes" option for staff. We
    # open it before screenshotting so the option list is visible.
    find(".notifications-type-filter .select-kit-header").click
    expect(page).to have_css(
      ".notifications-type-filter .select-kit-row[data-value='mod_notes']",
      wait: 5,
    )
    sleep 0.3
    shot("23_notifications_page_type_filter_staff")
  end

  it "24. captures the regular-user notifications page (Type filter has NO mod_notes)" do
    seed_notifications_for(stranger, mod_note_count: 0)

    sign_in(stranger)
    visit("/u/#{stranger.username}/notifications")
    expect(page).to have_css(".user-notifications-filter", wait: 15)
    expect(page).to have_css(".notifications-type-filter", wait: 10)
    find(".notifications-type-filter .select-kit-header").click
    # The dropdown must NOT contain the mod_notes row for a non-staff
    # user — the staff-only option is gated on currentUser.staff.
    expect(page).to have_no_css(
      ".notifications-type-filter .select-kit-row[data-value='mod_notes']",
      wait: 5,
    )
    sleep 0.3
    shot("24_notifications_page_type_filter_regular_user")
  end

  it "25. captures the staff notifications page filtered to ?type=mod_notes" do
    seed_notifications_for(admin, mod_note_count: 3)

    sign_in(admin)
    visit("/u/#{admin.username}/notifications?type=mod_notes")
    expect(page).to have_css(".user-notifications-filter", wait: 15)
    # The MenuItem `<li>` uses just the className from the notification
    # model — `.notification.custom`, no .item prefix (verified against
    # discourse/discourse:frontend/discourse/app/components/user-menu/
    # menu-item.gjs). Only the mod-note custom rows should render; the
    # seeded "mentioned" row gets filtered out by the
    # NotificationsController patch's data-LIKE scope.
    expect(page).to have_css(".notification.custom", minimum: 3, wait: 10)
    expect(page).to have_no_css(".notification.mentioned")
    sleep 0.3
    shot("25_notifications_page_filtered_to_mod_notes")
  end

  it "26. captures the staff mod-notes panel with the new View more footer link" do
    3.times do |i|
      seed_topic_with_note(
        title: "View-more demo triage topic #{i + 1}",
        note: "Triage note #{i + 1} — needs follow-up.",
      )
    end

    sign_in(admin)
    visit("/")
    expect(page).to have_css(".d-header", wait: 15)
    find(".header-dropdown-toggle.current-user button", match: :first).click
    expect(page).to have_css("#user-menu-button-discourse-mod-notes", wait: 15)
    find("#user-menu-button-discourse-mod-notes").click
    expect(page).to have_css(".mod-notes-panel .mod-notes-item", minimum: 3, wait: 15)
    # The footer link is the deep-link into the notifications page with
    # ?type=mod_notes pre-applied — wires #1 and #3 of this change set
    # together.
    expect(page).to have_css(
      ".mod-notes-panel a.mod-notes-view-more[href*='type=mod_notes']",
      wait: 5,
    )
    sleep 0.3
    shot("26_mod_notes_panel_with_view_more_link")
  end
end
