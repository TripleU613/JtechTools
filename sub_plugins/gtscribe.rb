# frozen_string_literal: true

# Jtech sub-plugin: gtscribe dictation — adds a microphone button to the
# composer toolbar that streams 16 kHz PCM audio over WebSocket to a
# gtscribe-server relay and writes live speech-to-text at the cursor.
# Ported from https://github.com/alltechdev/gtscribe (discourse-component).
# Instance_eval'd by plugin.rb in the Plugin::Instance context.

register_asset "stylesheets/gtscribe.scss"
register_svg_icon "microphone-lines"

module ::DiscourseGtscribe
  def self.enabled?
    SiteSetting.jtech_enabled && SiteSetting.gtscribe_enabled
  end

  def self.allowed_for?(user)
    return false unless enabled?
    return false if user.blank?
    return false if SiteSetting.gtscribe_relay_url.to_s.strip.blank?

    group_ids = SiteSetting.gtscribe_allowed_groups_map
    return true if group_ids.blank?

    user.in_any_groups?(group_ids)
  end
end
