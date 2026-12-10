# frozen_string_literal: true

module ::DiscourseDualLogin
  class AccountsController < ::ApplicationController
    include DiscourseDualLogin::Exchange
    include DiscourseDualLogin::RenderErrors

    requires_plugin "jtech-tools"
    before_action :ensure_logged_in

    # Switching is a login and unlinking a logout; core allows both on an
    # archived site.
    allow_when_archived :switch, :unlink

    SWITCH_PER_USER_PER_MINUTE = 30
    SWITCH_PER_PAIR_PER_MINUTE = 10
    SWITCH_PER_PAIR_PER_HOUR = 60
    UNLINK_PER_MINUTE = 10

    def switch
      raise Discourse::NotFound unless DiscourseDualLogin.enabled?
      params.require(:user_id)
      RateLimiter.new(
        current_user,
        "jtech-dual-login-switch",
        SWITCH_PER_USER_PER_MINUTE,
        1.minute,
      ).performed!

      target_id = resolve_dual_login_target!
      low, high = [current_user.id, target_id].sort
      RateLimiter.new(
        nil,
        "jtech-dual-login-switch-#{low}-#{high}",
        SWITCH_PER_PAIR_PER_MINUTE,
        1.minute,
      ).performed!
      RateLimiter.new(
        nil,
        "jtech-dual-login-switch-hr-#{low}-#{high}",
        SWITCH_PER_PAIR_PER_HOUR,
        1.hour,
      ).performed!

      dual_login_switch!(to_user_id: target_id)
      render json: success_json
    end

    # Signs this browser out of one account it holds but isn't using, and of
    # any it could only reach through that one. Only removes access, so it
    # works with the module switch off.
    def unlink
      params.require(:user_id)
      browser_token = ensure_dual_login_browser_session!
      RateLimiter.new(
        current_user,
        "jtech-dual-login-unlink",
        UNLINK_PER_MINUTE,
        1.minute,
      ).performed!

      rows = Link.where(active_token_id: browser_token.id, active_user_id: current_user.id).to_a
      raise Error.new(:not_linked) if rows.empty?
      link = rows.find { |l| l.dormant_user_id == params[:user_id].to_s.to_i }
      raise Error.new(:stale) if link.nil?

      User.transaction do
        lock_dual_login_users!([current_user.id, *rows.map(&:dormant_user_id)])
        with_authenticated_session do |identity|
          raise Discourse::InvalidAccess unless identity.id == current_user.id

          ended = Ender.end_links!([link], reason: nil)
          raise Error.new(:not_linked) if ended != 1

          AuditLog.record!(
            "jtech_dual_login_unlink",
            acting_user: identity,
            target_user: User.find_by(id: link.dormant_user_id),
            ip: request.remote_ip,
          )

          # Only rows whose users are all locked above: a browser that gained
          # an account since was switched, and its rows left this token.
          remaining =
            Link.where(
              active_token_id: browser_token.id,
              dormant_user_id: rows.map(&:dormant_user_id),
            ).to_a
          Ender.prune!(remaining, log: false)
        end
      end

      render json: success_json
    end

    private

    # Only an account linked directly to this one, by the admin's grant. A
    # member with no links at all gets the same answer as a disabled module.
    def resolve_dual_login_target!
      linked = Grant.linked_ids(current_user.id)
      raise Discourse::NotFound if linked.empty?

      target_id = params[:user_id].to_s.to_i
      raise Error.new(:stale) if linked.exclude?(target_id)
      target_id
    end
  end
end
