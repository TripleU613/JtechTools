# frozen_string_literal: true

module ::DiscourseMemberSubdomains
  module Manager
    def self.create!(
      user:,
      label:,
      record_type:,
      target:,
      provider: DiscourseMemberSubdomains.provider
    )
      ensure_configured!

      clean_label = Validator.validate_label!(Validator.normalize_label(label))
      clean_type = Validator.validate_type!(Validator.normalize_type(record_type))
      clean_target =
        Validator.validate_target!(clean_type, Validator.normalize_target(clean_type, target))

      DistributedMutex.synchronize("member_subdomains_user_#{user.id}") do
        if !user.staff? &&
             Subdomain.where(user_id: user.id).count >= SiteSetting.member_subdomains_max_per_user
          raise ValidationError,
                "You have reached the limit of #{SiteSetting.member_subdomains_max_per_user} subdomain(s)."
        end

        if Subdomain.where("LOWER(label) = ?", clean_label).exists?
          raise ValidationError, "That subdomain is already taken."
        end

        AiReviewer.check!(
          user: user,
          label: clean_label,
          record_type: clean_type,
          target: clean_target,
        )

        domains = DiscourseMemberSubdomains.domains
        created = {}

        begin
          domains.each do |domain|
            record_id =
              provider.upsert(
                domain,
                label: clean_label,
                record_type: clean_type,
                target: clean_target,
              )
            created[domain.name] = record_id
          end

          Subdomain.create!(
            user_id: user.id,
            label: clean_label,
            record_type: clean_type,
            target: clean_target,
            provider_records: created,
          )
        rescue ActiveRecord::RecordNotUnique
          rollback_created(provider, domains, created, clean_label, clean_type)
          raise ValidationError, "That subdomain is already taken."
        rescue StandardError
          rollback_created(provider, domains, created, clean_label, clean_type)
          raise
        end
      end
    end

    def self.update!(
      subdomain:,
      record_type:,
      target:,
      user: subdomain.user,
      provider: DiscourseMemberSubdomains.provider
    )
      ensure_configured!

      clean_type = Validator.validate_type!(Validator.normalize_type(record_type))
      clean_target =
        Validator.validate_target!(clean_type, Validator.normalize_target(clean_type, target))

      AiReviewer.check!(
        user: user,
        label: subdomain.label,
        record_type: clean_type,
        target: clean_target,
      )

      domains = DiscourseMemberSubdomains.domains
      records = (subdomain.provider_records || {}).dup

      domains.each do |domain|
        existing_id = records[domain.name]
        record_id =
          provider.upsert(
            domain,
            label: subdomain.label,
            record_type: clean_type,
            target: clean_target,
            existing_id: existing_id,
          )
        records[domain.name] = record_id
      end

      subdomain.update!(record_type: clean_type, target: clean_target, provider_records: records)
      subdomain
    end

    def self.destroy!(subdomain:, provider: DiscourseMemberSubdomains.provider)
      domains = DiscourseMemberSubdomains.domains
      records = subdomain.provider_records || {}

      domains.each do |domain|
        record_id = records[domain.name]
        next if record_id.blank? && SiteSetting.member_subdomains_provider == "cloudflare"

        provider.delete(
          domain,
          record_id: record_id,
          label: subdomain.label,
          record_type: subdomain.record_type,
        )
      end

      subdomain.destroy!
    end

    def self.ensure_configured!
      return if DiscourseMemberSubdomains.configured?

      raise ValidationError, "Member subdomains are not configured yet."
    end

    def self.rollback_created(provider, domains, created, label, record_type)
      created.each do |domain_name, record_id|
        domain = domains.find { |d| d.name == domain_name }
        next unless domain

        provider.delete(domain, record_id: record_id, label: label, record_type: record_type)
      rescue StandardError => e
        Rails.logger.warn("#{LOG_TAG} rollback failed for #{label}.#{domain_name}: #{e.message}")
      end
    end
  end
end
