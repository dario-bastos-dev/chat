/* global axios */
import CacheEnabledApiClient from './CacheEnabledApiClient';

class Inboxes extends CacheEnabledApiClient {
  constructor() {
    super('inboxes', { accountScoped: true });
  }

  // eslint-disable-next-line class-methods-use-this
  get cacheModelName() {
    return 'inbox';
  }

  getCampaigns(inboxId) {
    return axios.get(`${this.url}/${inboxId}/campaigns`);
  }

  deleteInboxAvatar(inboxId) {
    return axios.delete(`${this.url}/${inboxId}/avatar`);
  }

  getAgentBot(inboxId) {
    return axios.get(`${this.url}/${inboxId}/agent_bot`);
  }

  setAgentBot(inboxId, botId, config = {}) {
    return axios.post(`${this.url}/${inboxId}/set_agent_bot`, {
      agent_bot: botId,
      initial_conversation_status: config.initialConversationStatus,
      event_names: config.eventNames,
      conversation_custom_attribute_keys:
        config.conversationCustomAttributeKeys,
      contact_custom_attribute_keys: config.contactCustomAttributeKeys,
    });
  }

  syncTemplates(inboxId) {
    return axios.post(`${this.url}/${inboxId}/sync_templates`);
  }

  getMessageTemplates(inboxId, params = {}, config = {}) {
    return axios.get(`${this.url}/${inboxId}/message_templates`, {
      ...config,
      params,
    });
  }

  updateWhatsappBusinessManagementToken(inboxId, businessManagementToken) {
    return axios.put(
      `${this.url}/${inboxId}/whatsapp_business_management_token`,
      {
        business_management_token: businessManagementToken,
      }
    );
  }

  getWhatsappProfile(inboxId) {
    return axios.get(`${this.url}/${inboxId}/whatsapp_profile`);
  }

  updateWhatsappProfile(inboxId, { profilePicture, websites = [], ...fields }) {
    const formData = new FormData();
    Object.entries(fields).forEach(([key, value]) => {
      formData.append(key, value ?? '');
    });
    // Meta clears the list when no website is sent, so an empty array
    // still needs one blank entry.
    if (websites.length) {
      websites.forEach(website => formData.append('websites[]', website));
    } else {
      formData.append('websites[]', '');
    }
    if (profilePicture) {
      formData.append('profile_picture', profilePicture);
    }
    return axios.post(
      `${this.url}/${inboxId}/update_whatsapp_profile`,
      formData
    );
  }

  createMessageTemplate(inboxId, template) {
    return axios.post(`${this.url}/${inboxId}/message_templates`, { template });
  }

  updateMessageTemplate(inboxId, name, language, template) {
    return axios.patch(`${this.url}/${inboxId}/message_templates/${name}`, {
      language,
      template,
    });
  }

  deleteMessageTemplate(inboxId, name) {
    return axios.delete(`${this.url}/${inboxId}/message_templates/${name}`);
  }

  uploadMessageTemplateMedia(inboxId, file, format) {
    const formData = new FormData();
    formData.append('file', file);
    // Not `format`: the API routes default it to 'json' and route defaults win
    // over the body, so the header format would never reach the controller.
    formData.append('header_format', format);
    return axios.post(
      `${this.url}/${inboxId}/message_templates/media`,
      formData
    );
  }

  // Evolution API methods
  getEvolutionQRCode(inboxId, params = {}) {
    return axios.get(`${this.url}/${inboxId}/evolution_qrcode`, { params });
  }

  getEvolutionStatus(inboxId) {
    return axios.get(`${this.url}/${inboxId}/evolution_status`);
  }

  createEvolutionInstance(inboxId) {
    return axios.post(`${this.url}/${inboxId}/evolution_create_instance`);
  }

  disconnectEvolution(inboxId) {
    return axios.post(`${this.url}/${inboxId}/evolution_disconnect`);
  }

  // Evolution GO API methods
  getEvolutionGoQRCode(inboxId) {
    return axios.get(`${this.url}/${inboxId}/evolution_go_qrcode`);
  }

  getEvolutionGoPairingCode(inboxId, params = {}) {
    return axios.get(`${this.url}/${inboxId}/evolution_go_pairing`, { params });
  }

  getEvolutionGoStatus(inboxId) {
    return axios.get(`${this.url}/${inboxId}/evolution_go_status`);
  }

  createEvolutionGoInstance(inboxId) {
    return axios.post(`${this.url}/${inboxId}/evolution_go_create_instance`);
  }

  disconnectEvolutionGo(inboxId) {
    return axios.post(`${this.url}/${inboxId}/evolution_go_disconnect`);
  }

  createWhatsappGroup(inboxId, { name, participants, description, message }) {
    return axios.post(`${this.url}/${inboxId}/whatsapp_groups`, {
      name,
      participants,
      description,
      message,
    });
  }

  getEvolutionGoSettings(inboxId) {
    return axios.get(`${this.url}/${inboxId}/evolution_go_settings`);
  }

  createCSATTemplate(inboxId, template) {
    return axios.post(`${this.url}/${inboxId}/csat_template`, {
      template,
    });
  }

  getCSATTemplateStatus(inboxId) {
    return axios.get(`${this.url}/${inboxId}/csat_template`);
  }

  analyzeCSATTemplateUtility(inboxId, template) {
    return axios.post(`${this.url}/${inboxId}/csat_template/analyze`, {
      template,
    });
  }

  resetSecret(inboxId) {
    return axios.post(`${this.url}/${inboxId}/reset_secret`);
  }

  rotateHmacToken(inboxId) {
    return axios.post(`${this.url}/${inboxId}/rotate_hmac_token`);
  }

  enableWhatsappCalling(inboxId) {
    return axios.post(`${this.url}/${inboxId}/enable_whatsapp_calling`);
  }

  disableWhatsappCalling(inboxId) {
    return axios.post(`${this.url}/${inboxId}/disable_whatsapp_calling`);
  }

  setInboundCalls(inboxId, enabled) {
    return axios.post(`${this.url}/${inboxId}/set_inbound_calls`, {
      inbound_calls_enabled: enabled,
    });
  }

  setCallRecording(inboxId, { recordingEnabled, transcriptionEnabled }) {
    return axios.post(`${this.url}/${inboxId}/set_call_recording`, {
      recording_enabled: recordingEnabled,
      transcription_enabled: transcriptionEnabled,
    });
  }

  setCallRouting(
    inboxId,
    {
      ringStrategy,
      ringStepSeconds,
      assigneeRingsFirst,
      callCooldownSeconds,
      businessHoursCallsEnabled,
    }
  ) {
    return axios.patch(`${this.url}/${inboxId}/call_routing`, {
      ring_strategy: ringStrategy,
      ring_step_seconds: ringStepSeconds,
      assignee_rings_first: assigneeRingsFirst,
      call_cooldown_seconds: callCooldownSeconds,
      business_hours_calls_enabled: businessHoursCallsEnabled,
    });
  }

  // kind: 'greeting' | 'unanswered'; only 'unanswered' carries a ring time
  setCallAnnouncement(inboxId, kind, { enabled, message, timeoutSeconds }) {
    return axios.patch(`${this.url}/${inboxId}/call_announcements/${kind}`, {
      enabled,
      message,
      timeout_seconds: timeoutSeconds,
    });
  }
}

export default new Inboxes();
