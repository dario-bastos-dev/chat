class AgentNotifications::DealNotificationsMailer < ApplicationMailer
  def deal_assignment(deal, agent, assigner)
    return unless smtp_config_set_or_development?

    @agent = agent
    @deal = deal
    @assigner = assigner
    @action_url = app_account_pipeline_deals_url(account_id: deal.account_id, pipeline_id: deal.pipeline_id, deal: deal.id)
    subject = I18n.t('notifications.deal_assignment_email.subject', name: @agent.available_name, title: @deal.title)
    send_mail_with_liquid(to: @agent.email, subject: subject) and return
  end

  private

  def liquid_locals
    super.merge({
                  notification_settings_url: "#{app_account_url(@deal.account_id)}/profile/settings",
                  deal_assignment: deal_assignment_texts
                })
  end

  def deal_assignment_texts
    {
      'greeting' => I18n.t('notifications.deal_assignment_email.greeting', name: @agent.available_name),
      'intro' => intro_text,
      'title' => @deal.title,
      'details' => I18n.t('notifications.deal_assignment_email.details', pipeline: @deal.pipeline.name, stage: @deal.stage.name),
      'contact' => I18n.t('notifications.deal_assignment_email.contact', name: @deal.contact.name),
      'action' => I18n.t('notifications.deal_assignment_email.action')
    }
  end

  def intro_text
    return I18n.t('notifications.deal_assignment_email.intro') if @assigner.blank?

    I18n.t('notifications.deal_assignment_email.intro_by', assigner: @assigner.available_name)
  end
end
