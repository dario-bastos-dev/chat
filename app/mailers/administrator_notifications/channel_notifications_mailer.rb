class AdministratorNotifications::ChannelNotificationsMailer < AdministratorNotifications::BaseMailer
  def facebook_disconnect(inbox)
    subject = 'Your Facebook page connection has expired'
    send_notification(subject, action_url: inbox_url(inbox))
  end

  def instagram_disconnect(inbox)
    subject = 'Your Instagram connection has expired'
    send_notification(subject, action_url: inbox_url(inbox))
  end

  def tiktok_disconnect(inbox)
    subject = 'Your TikTok connection has expired'
    send_notification(subject, action_url: inbox_url(inbox))
  end

  def whatsapp_disconnect(inbox)
    phone_number = inbox.channel.phone_number
    subject = I18n.t('administrator_notifications.whatsapp_disconnect.subject', inbox_name: inbox.name, phone_number: phone_number)
    send_notification(subject, action_url: inbox_url(inbox), meta: whatsapp_disconnect_texts(inbox.name, phone_number))
  end

  def email_disconnect(inbox)
    subject = 'Your email inbox has been disconnected. Please update the credentials for SMTP/IMAP'
    send_notification(subject, action_url: inbox_url(inbox))
  end

  private

  def whatsapp_disconnect_texts(inbox_name, phone_number)
    {
      'greeting' => I18n.t('administrator_notifications.whatsapp_disconnect.greeting'),
      'intro' => I18n.t('administrator_notifications.whatsapp_disconnect.intro'),
      'inbox' => I18n.t('administrator_notifications.whatsapp_disconnect.inbox', inbox_name: inbox_name),
      'phone_number' => I18n.t('administrator_notifications.whatsapp_disconnect.phone_number', phone_number: phone_number),
      'instructions' => I18n.t('administrator_notifications.whatsapp_disconnect.instructions'),
      'action' => I18n.t('administrator_notifications.whatsapp_disconnect.action'),
      'sent_by' => I18n.t('administrator_notifications.whatsapp_disconnect.sent_by')
    }
  end
end
