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

  # Lets the relay tell this forum's members from scripts that only copy
  # the forum's Origin header: it checks the signature with the same secret.
  # The pass names the member, so the relay can limit or refuse one, and
  # the address it was given to, so it is no use passed on to anyone else.
  def self.pass(user:, ip:, expires_in: 1.hour)
    secret = SiteSetting.gtscribe_pass_secret.to_s.strip
    address = pass_address(ip)
    return if secret.blank? || user.blank? || address.blank?

    expiry = expires_in.from_now.to_i
    signature =
      OpenSSL::HMAC.hexdigest("SHA256", secret, "gtscribe-pass:#{expiry}:#{user.id}:#{address}")
    "#{expiry}_#{user.id}_#{address.tr(":", "-")}_#{signature}"
  end

  # The relay counts an IPv6 visitor by its /64, as phones and homes change
  # the rest of the address.
  def self.pass_address(ip)
    address = IPAddr.new(ip.to_s)
    address = address.native if address.ipv4_mapped?
    address.ipv6? ? address.mask(64).to_s : address.to_s
  rescue IPAddr::InvalidAddressError
    nil
  end
end
