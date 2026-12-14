import { flushPromises, shallowMount } from '@vue/test-utils';
import { REPLY_EDITOR_MODES } from 'dashboard/components/widgets/WootWriter/constants';
import { nextTick } from 'vue';
import { createStore } from 'vuex';
import { DirectUpload } from 'activestorage';
import ReplyBox from '../ReplyBox.vue';
import WhatsappTemplates from '../WhatsappTemplates/Modal.vue';
import { emitter } from 'shared/helpers/mitt';
import { BUS_EVENTS } from 'shared/constants/busEvents';
import { appendSignature } from 'dashboard/helper/editorHelper';

const CHANNELS = [
  { name: 'WhatsApp Cloud', inbox: { channel_type: 'Channel::Whatsapp' } },
  {
    name: 'Twilio WhatsApp',
    inbox: { channel_type: 'Channel::TwilioSms', medium: 'whatsapp' },
  },
  { name: 'API', inbox: { channel_type: 'Channel::Api' } },
  { name: 'Instagram', inbox: { channel_type: 'Channel::Instagram' } },
  { name: 'TikTok', inbox: { channel_type: 'Channel::Tiktok' } },
  { name: 'Facebook', inbox: { channel_type: 'Channel::FacebookPage' } },
  { name: 'Line', inbox: { channel_type: 'Channel::Line' } },
  { name: 'Telegram', inbox: { channel_type: 'Channel::Telegram' } },
  { name: 'Email', inbox: { channel_type: 'Channel::Email' } },
  { name: 'Web widget', inbox: { channel_type: 'Channel::WebWidget' } },
];

const exemptFromMessagingWindow = name =>
  ['WhatsApp Cloud', 'Twilio WhatsApp', 'API'].includes(name);

const REPLIABLE = {
  id: 1,
  inbox_id: 1,
  can_reply: true,
  status: 'open',
  meta: { sender: { id: 2 } },
  messages: [],
};

const buildStore = ({
  inbox,
  chat,
  templates,
  drafts = {},
  inboxes,
  isMetaMessageSendingDisabled = false,
  uiSettings = {},
  signature = '',
  globalConfig = {},
}) =>
  createStore({
    state: {
      chat: { ...REPLIABLE, ...chat },
      replyEditorMode: REPLY_EDITOR_MODES.REPLY,
      drafts: { ...drafts },
    },
    mutations: {
      selectChat: (s, c) => {
        s.chat = c;
      },
      setReplyEditorMode: (s, mode) => {
        s.replyEditorMode = mode;
      },
      setDraft: (s, { key, message }) => {
        s.drafts = { ...s.drafts, [key]: message };
      },
    },
    actions: {
      'draftMessages/setReplyEditorMode': ({ commit }, { mode }) =>
        commit('setReplyEditorMode', mode),
      'draftMessages/set': ({ commit }, payload) => commit('setDraft', payload),
    },
    getters: {
      getSelectedChat: s => s.chat,
      getCurrentUser: () => ({ id: 7, name: 'Agent', accounts: [] }),
      getCurrentAccountId: () => 1,
      getMessageSignature: () => signature,
      getUISettings: () => uiSettings,
      getLastEmailInSelectedChat: () => null,
      'globalConfig/get': () => globalConfig,
      'globalConfig/isMetaMessageSendingDisabled': () =>
        isMetaMessageSendingDisabled,
      'inboxes/getInbox': () => inboxId => ({
        id: inboxId,
        ...(inboxes?.[inboxId] || inbox),
      }),
      'inboxes/getWhatsAppTemplates': () => () => templates,
      'contacts/getContact': () => () => ({}),
      'draftMessages/get': s => key => s.drafts[key] || '',
      'draftMessages/getReplyEditorMode': s => s.replyEditorMode,
      'accounts/isFeatureEnabledonAccount': () => () => false,
      'accounts/getAccount': () => () => ({}),
      'portals/allPortals': () => [],
      'integrations/getUIFlags': () => ({ isFetching: false }),
    },
  });

const mountWith = ({
  inbox,
  chat,
  templates = [{ name: 'greeting' }],
  drafts,
  inboxes,
  isMetaMessageSendingDisabled,
  uiSettings,
  signature,
  globalConfig,
}) => {
  const store = buildStore({
    inbox,
    chat,
    templates,
    drafts,
    inboxes,
    isMetaMessageSendingDisabled,
    uiSettings,
    signature,
    globalConfig,
  });
  const wrapper = shallowMount(ReplyBox, {
    global: {
      plugins: [store],
      mocks: { $t: key => key },
      // The bottom panel sits inside a <Transition>, which shallowMount stubs
      // without rendering its children.
      stubs: { transition: false },
    },
  });
  return { wrapper, store };
};

const topPanel = wrapper =>
  wrapper.findComponent({ name: 'ReplyTopPanel' }).props();
const bottomPanel = wrapper =>
  wrapper.findComponent({ name: 'ReplyBottomPanel' }).props();
const editor = wrapper =>
  wrapper.findComponent({ name: 'WootMessageEditor' }).props();

describe('ReplyBox', () => {
  describe('Instagram incident restriction', () => {
    it('opens in note mode and restores only the private-note draft', async () => {
      const { wrapper, store } = mountWith({
        inbox: { channel_type: 'Channel::Instagram' },
        isMetaMessageSendingDisabled: true,
        drafts: {
          'draft-1-REPLY': 'unsent public reply',
          'draft-1-NOTE': 'incident note',
        },
      });
      await nextTick();

      expect(topPanel(wrapper).mode).toBe(REPLY_EDITOR_MODES.NOTE);
      expect(topPanel(wrapper).isReplyRestricted).toBe(true);
      expect(bottomPanel(wrapper).isOnPrivateNote).toBe(true);
      expect(editor(wrapper).editorId).toBe('draft-1-NOTE');
      expect(wrapper.vm.message).toBe('incident note');
      expect(store.getters['draftMessages/getReplyEditorMode']).toBe(
        REPLY_EDITOR_MODES.NOTE
      );
      expect(store.getters['draftMessages/get']('draft-1-REPLY')).toBe(
        'unsent public reply'
      );
    });

    it('preserves draft ownership when switching to a restricted conversation', async () => {
      const drafts = {
        'draft-1-REPLY': 'conversation A reply',
        'draft-1-NOTE': 'conversation A note',
        'draft-2-REPLY': 'conversation B reply',
        'draft-2-NOTE': 'conversation B note',
      };
      const { wrapper, store } = mountWith({
        inbox: { channel_type: 'Channel::WebWidget' },
        inboxes: {
          1: { channel_type: 'Channel::WebWidget' },
          2: { channel_type: 'Channel::Instagram' },
        },
        drafts,
        isMetaMessageSendingDisabled: true,
      });
      await nextTick();

      store.commit('selectChat', { ...REPLIABLE, id: 2, inbox_id: 2 });
      await nextTick();

      expect(editor(wrapper)).toMatchObject({
        editorId: 'draft-2-NOTE',
        modelValue: 'conversation B note',
      });
      Object.entries(drafts).forEach(([key, message]) => {
        expect(store.getters['draftMessages/get'](key)).toBe(message);
      });
    });
  });

  describe.each(CHANNELS)('$name', ({ name, inbox }) => {
    it('locks the composer and hides template sends when the conversation has an AI assignee', () => {
      const { wrapper } = mountWith({
        inbox,
        chat: {
          status: 'pending',
          meta: { sender: { id: 2 }, assignee_type: 'AgentBot' },
        },
      });

      expect(topPanel(wrapper).isReplyRestricted).toBe(true);
      expect(bottomPanel(wrapper).enableWhatsAppTemplates).toBe(false);
      expect(bottomPanel(wrapper).enableContentTemplates).toBe(false);
      // The note composer stays usable — this is a restriction, not a lockout.
      expect(topPanel(wrapper).isEditorDisabled).toBe(false);
    });

    it('opens directly in note mode when the conversation has an AI assignee', () => {
      const { wrapper, store } = mountWith({
        inbox,
        chat: {
          can_reply: false,
          status: 'pending',
          meta: { sender: { id: 2 }, assignee_type: 'AgentBot' },
        },
      });

      expect(bottomPanel(wrapper).isOnPrivateNote).toBe(true);
      expect(store.getters['draftMessages/getReplyEditorMode']).toBe(
        REPLY_EDITOR_MODES.NOTE
      );
      expect(topPanel(wrapper).isEditorDisabled).toBe(false);
    });

    it('opens in reply mode for every other conversation', () => {
      const { wrapper, store } = mountWith({ inbox });

      expect(bottomPanel(wrapper).isOnPrivateNote).toBe(false);
      expect(store.getters['draftMessages/getReplyEditorMode']).toBe(
        REPLY_EDITOR_MODES.REPLY
      );
    });

    it.each(['open', 'resolved', 'snoozed'])(
      'keeps the composer available when a %s conversation has an AI assignee',
      status => {
        const { wrapper } = mountWith({
          inbox,
          chat: {
            status,
            meta: { sender: { id: 2 }, assignee_type: 'AgentBot' },
          },
        });

        expect(topPanel(wrapper).isReplyRestricted).toBe(false);
        expect(bottomPanel(wrapper).enableWhatsAppTemplates).toBe(true);
      }
    );

    it('leaves the composer open when a human owns a pending conversation', () => {
      const { wrapper } = mountWith({
        inbox,
        chat: {
          status: 'pending',
          meta: { sender: { id: 2 }, assignee_type: 'User' },
        },
      });

      expect(topPanel(wrapper).isReplyRestricted).toBe(false);
      expect(bottomPanel(wrapper).enableWhatsAppTemplates).toBe(true);
    });

    it('matches the existing messaging-window rule when no bot is involved', () => {
      const { wrapper } = mountWith({
        inbox,
        chat: { can_reply: false, status: 'resolved' },
      });

      const stillRepliable = exemptFromMessagingWindow(name);
      expect(topPanel(wrapper).isReplyRestricted).toBe(!stillRepliable);
      expect(bottomPanel(wrapper).enableWhatsAppTemplates).toBe(stillRepliable);
      // WhatsApp/API disable the editor and steer to templates; everywhere
      // else the composer falls back to a usable private note.
      expect(topPanel(wrapper).isEditorDisabled).toBe(stillRepliable);
    });
  });

  it('locks the composer when the conversation has a Captain assistant assignee', () => {
    const { wrapper } = mountWith({
      inbox: { channel_type: 'Channel::WebWidget' },
      chat: {
        status: 'pending',
        meta: {
          sender: { id: 2 },
          assignee_type: 'Captain::Assistant',
        },
      },
    });

    expect(topPanel(wrapper).isReplyRestricted).toBe(true);
    expect(bottomPanel(wrapper).isOnPrivateNote).toBe(true);
  });

  it('hides the template action when the inbox has no templates synced', () => {
    const { wrapper } = mountWith({
      inbox: { channel_type: 'Channel::Whatsapp' },
      chat: { can_reply: false, status: 'open' },
      templates: [],
    });

    expect(bottomPanel(wrapper).enableWhatsAppTemplates).toBe(false);
    expect(topPanel(wrapper).isReplyRestricted).toBe(false);
  });

  describe('drafts', () => {
    const DRAFTS = {
      'draft-1-REPLY': 'half typed reply',
      'draft-1-NOTE': 'a note',
    };

    it('loads the note draft while the conversation has an AI assignee', async () => {
      const { wrapper } = mountWith({
        inbox: { channel_type: 'Channel::WebWidget' },
        chat: {
          status: 'pending',
          meta: { sender: { id: 2 }, assignee_type: 'AgentBot' },
        },
        drafts: DRAFTS,
      });
      await nextTick();

      expect(editor(wrapper)).toMatchObject({
        editorId: 'draft-1-NOTE',
        modelValue: 'a note',
      });
    });

    it('leaves the saved reply draft intact and restores it on takeover', async () => {
      const { wrapper, store } = mountWith({
        inbox: { channel_type: 'Channel::WebWidget' },
        chat: {
          status: 'pending',
          meta: { sender: { id: 2 }, assignee_type: 'AgentBot' },
        },
        drafts: DRAFTS,
      });
      await nextTick();
      expect(store.getters['draftMessages/get']('draft-1-REPLY')).toBe(
        'half typed reply'
      );

      store.commit('selectChat', {
        ...REPLIABLE,
        status: 'open',
        meta: { sender: { id: 2 }, assignee_type: 'User' },
      });
      await nextTick();

      expect(editor(wrapper)).toMatchObject({
        editorId: 'draft-1-REPLY',
        modelValue: 'half typed reply',
      });
    });
  });

  it('offers content templates on Twilio WhatsApp when the conversation has no AI assignee', () => {
    const { wrapper } = mountWith({
      inbox: { channel_type: 'Channel::TwilioSms', medium: 'whatsapp' },
      chat: { can_reply: true, status: 'open' },
    });

    expect(bottomPanel(wrapper).enableContentTemplates).toBe(true);
  });

  describe('on selecting a conversation', () => {
    const selectChat = async chat => {
      const { wrapper, store } = mountWith({
        inbox: { channel_type: 'Channel::WebWidget' },
      });
      store.commit('selectChat', { ...REPLIABLE, id: 99, ...chat });
      await nextTick();
      return { wrapper, store };
    };

    it('switches to note mode when a pending conversation has an AI assignee', async () => {
      const { wrapper } = await selectChat({
        status: 'pending',
        meta: { sender: { id: 2 }, assignee_type: 'AgentBot' },
      });

      expect(bottomPanel(wrapper).isOnPrivateNote).toBe(true);
    });

    it('stays in reply mode when a human owns a pending conversation', async () => {
      const { wrapper } = await selectChat({
        status: 'pending',
        meta: { sender: { id: 2 }, assignee_type: 'User' },
      });

      expect(bottomPanel(wrapper).isOnPrivateNote).toBe(false);
    });

    it('closes an open template modal when a bot takes over the conversation', async () => {
      const { wrapper, store } = mountWith({
        inbox: { channel_type: 'Channel::Whatsapp' },
      });
      wrapper
        .findComponent({ name: 'ReplyBottomPanel' })
        .vm.$emit('selectWhatsappTemplate');
      await nextTick();
      expect(wrapper.findComponent(WhatsappTemplates).props('show')).toBe(true);

      store.commit('selectChat', {
        ...REPLIABLE,
        status: 'pending',
        meta: { sender: { id: 2 }, assignee_type: 'AgentBot' },
      });
      await nextTick();

      expect(wrapper.findComponent(WhatsappTemplates).props('show')).toBe(
        false
      );
    });

    it('returns to reply mode once the agent takes over', async () => {
      const { wrapper, store } = await selectChat({
        status: 'pending',
        meta: { sender: { id: 2 }, assignee_type: 'AgentBot' },
      });
      expect(bottomPanel(wrapper).isOnPrivateNote).toBe(true);

      store.commit('selectChat', {
        ...REPLIABLE,
        id: 99,
        status: 'open',
        meta: { sender: { id: 2 }, assignee_type: 'User' },
      });
      await nextTick();

      expect(bottomPanel(wrapper).isOnPrivateNote).toBe(false);
      expect(topPanel(wrapper).isReplyRestricted).toBe(false);
      expect(store.getters['draftMessages/getReplyEditorMode']).toBe(
        REPLY_EDITOR_MODES.REPLY
      );
    });

    it('keeps the agent in note mode after they chose it themselves', async () => {
      const { wrapper } = await selectChat({});
      wrapper
        .findComponent({ name: 'ReplyTopPanel' })
        .vm.$emit('setReplyMode', REPLY_EDITOR_MODES.NOTE);
      await nextTick();

      expect(bottomPanel(wrapper).isOnPrivateNote).toBe(true);
    });

    it('mirrors the forced note mode into the draftMessages store', async () => {
      const { store } = await selectChat({
        status: 'pending',
        meta: { sender: { id: 2 }, assignee_type: 'AgentBot' },
      });

      expect(store.getters['draftMessages/getReplyEditorMode']).toBe(
        REPLY_EDITOR_MODES.NOTE
      );
    });
  });

  describe('send shortcut', () => {
    const pressEnter = init =>
      document.dispatchEvent(
        new KeyboardEvent('keydown', { key: 'Enter', code: 'Enter', ...init })
      );

    it('ignores Enter while an IME composition is active', async () => {
      const { wrapper } = mountWith({
        inbox: { channel_type: 'Channel::WebWidget' },
        uiSettings: { editor_message_key: 'enter' },
      });
      await flushPromises();
      wrapper.vm.isFocused = true;
      const onSendReply = vi
        .spyOn(wrapper.vm, 'onSendReply')
        .mockImplementation(() => {});

      pressEnter({ key: 'Process', isComposing: true });
      expect(onSendReply).not.toHaveBeenCalled();

      pressEnter({});
      expect(onSendReply).toHaveBeenCalledTimes(1);

      wrapper.unmount();
    });
  });

  describe('attachments', () => {
    const inbox = {
      channel_type: 'Channel::Whatsapp',
      provider: 'evolution_go',
    };

    it('attaches the selected file to the reply', async () => {
      const { wrapper } = mountWith({ inbox });
      await nextTick();
      const file = new File(['image'], 'photo.png', { type: 'image/png' });

      bottomPanel(wrapper).onFileUpload({
        name: file.name,
        type: file.type,
        size: file.size,
        file,
      });

      await vi.waitFor(() => expect(wrapper.vm.attachedFiles).toHaveLength(1));
      expect(wrapper.vm.attachedFiles[0]).toMatchObject({
        resource: { name: 'photo.png' },
        isVoiceMessage: false,
      });
      wrapper.unmount();
    });

    it('attaches the recorded audio as a voice message', async () => {
      const { wrapper } = mountWith({ inbox });
      await nextTick();
      bottomPanel(wrapper).toggleAudioRecorder();
      await nextTick();
      const file = new File(['audio'], 'voice.mp3', { type: 'audio/mp3' });

      wrapper
        .findComponent({ name: 'AudioRecorder' })
        .vm.$emit('finishRecord', {
          name: file.name,
          type: file.type,
          size: file.size,
          file,
        });

      await vi.waitFor(() => expect(wrapper.vm.attachedFiles).toHaveLength(1));
      expect(wrapper.vm.attachedFiles[0]).toMatchObject({
        resource: { name: 'voice.mp3' },
        isVoiceMessage: true,
      });
      wrapper.unmount();
    });
  });

  describe('WhatsApp attachment size limit', () => {
    const BYTES_PER_MB = 1024 * 1024;
    const IMAGE = 'image/png';
    const AUDIO = 'audio/mp3';
    const VIDEO = 'video/mp4';
    const DOCUMENT = 'application/pdf';

    const selectFile = async ({ provider, configuredLimit, type, size }) => {
      const { wrapper } = mountWith({
        inbox: { channel_type: 'Channel::Whatsapp', provider },
        globalConfig: { maximumFileUploadSize: configuredLimit },
      });
      await nextTick();
      const file = new File(['content'], 'attachment', { type });
      Object.defineProperty(file, 'size', { value: size * BYTES_PER_MB });

      bottomPanel(wrapper).onFileUpload({
        name: file.name,
        type: file.type,
        size: file.size,
        file,
      });
      return wrapper;
    };

    const expectLimit = async ({ limit, ...options }) => {
      const emit = vi.spyOn(emitter, 'emit');
      const sizeAlert = [
        'newToastMessage',
        expect.objectContaining({ message: 'CONVERSATION.FILE_SIZE_LIMIT' }),
      ];

      const accepted = await selectFile({ ...options, size: limit });
      await vi.waitFor(() => expect(accepted.vm.attachedFiles).toHaveLength(1));
      expect(emit).not.toHaveBeenCalledWith(...sizeAlert);
      accepted.unmount();

      const rejected = await selectFile({ ...options, size: limit + 1 });
      expect(emit).toHaveBeenCalledWith(...sizeAlert);
      expect(rejected.vm.attachedFiles).toHaveLength(0);
      rejected.unmount();
    };

    afterEach(() => {
      vi.restoreAllMocks();
    });

    describe.each(['evolution', 'evolution_go'])('on %s', provider => {
      it.each([
        { type: IMAGE, configuredLimit: 64 },
        { type: AUDIO, configuredLimit: 64 },
        { type: VIDEO, configuredLimit: 64 },
        { type: DOCUMENT, configuredLimit: 64 },
        { type: IMAGE, configuredLimit: 4 },
        { type: AUDIO, configuredLimit: 10 },
        { type: VIDEO, configuredLimit: 10 },
        { type: DOCUMENT, configuredLimit: 200 },
      ])(
        'limits $type to the configured $configuredLimit MB',
        async ({ type, configuredLimit }) => {
          await expectLimit({
            provider,
            type,
            configuredLimit,
            limit: configuredLimit,
          });
        }
      );
    });

    describe.each(['whatsapp_cloud', 'default'])('on %s', provider => {
      it.each([
        { type: IMAGE, configuredLimit: 200, limit: 5 },
        { type: AUDIO, configuredLimit: 200, limit: 16 },
        { type: VIDEO, configuredLimit: 200, limit: 16 },
        { type: DOCUMENT, configuredLimit: 200, limit: 100 },
        { type: IMAGE, configuredLimit: 4, limit: 4 },
        { type: VIDEO, configuredLimit: 10, limit: 10 },
        { type: DOCUMENT, configuredLimit: 64, limit: 64 },
      ])(
        'limits $type to $limit MB when $configuredLimit MB is configured',
        async ({ type, configuredLimit, limit }) => {
          await expectLimit({ provider, type, configuredLimit, limit });
        }
      );
    });
  });

  describe('send button after recording audio', () => {
    const inbox = {
      channel_type: 'Channel::Whatsapp',
      provider: 'evolution_go',
    };
    const directUploads = { directUploadsEnabled: true };
    const voiceFile = new File(['audio'], 'voice.mp3', { type: 'audio/mp3' });

    const finishRecording = async (wrapper, file) => {
      await nextTick();
      wrapper.vm.message = 'Hello';
      bottomPanel(wrapper).toggleAudioRecorder();
      await nextTick();
      wrapper
        .findComponent({ name: 'AudioRecorder' })
        .vm.$emit('finishRecord', {
          name: file.name,
          type: file.type,
          size: file.size,
          file,
        });
      await nextTick();
    };

    afterEach(() => {
      vi.restoreAllMocks();
    });

    it('stays disabled until the direct upload attaches the audio', async () => {
      let completeUpload;
      vi.spyOn(DirectUpload.prototype, 'create').mockImplementation(
        callback => {
          completeUpload = callback;
        }
      );
      const { wrapper } = mountWith({ inbox, globalConfig: directUploads });

      await finishRecording(wrapper, voiceFile);
      expect(bottomPanel(wrapper).isSendDisabled).toBe(true);

      completeUpload(null, { signed_id: 'signed-voice' });
      await vi.waitFor(() =>
        expect(bottomPanel(wrapper).isSendDisabled).toBe(false)
      );
      expect(wrapper.vm.attachedFiles[0].blobSignedId).toBe('signed-voice');
      wrapper.unmount();
    });

    it('stays disabled after a failed upload until the recording is discarded', async () => {
      vi.spyOn(DirectUpload.prototype, 'create').mockImplementation(callback =>
        callback('Upload failed')
      );
      const { wrapper } = mountWith({ inbox, globalConfig: directUploads });

      await finishRecording(wrapper, voiceFile);
      expect(bottomPanel(wrapper).isSendDisabled).toBe(true);

      bottomPanel(wrapper).toggleAudioRecorder();
      await nextTick();
      expect(bottomPanel(wrapper).isSendDisabled).toBe(false);
      wrapper.unmount();
    });

    it('does not send when the audio exceeds the size limit', async () => {
      const { wrapper, store } = mountWith({ inbox });
      const dispatch = vi.spyOn(store, 'dispatch');
      const oversizedFile = new File(['audio'], 'voice.mp3', {
        type: 'audio/mp3',
      });
      Object.defineProperty(oversizedFile, 'size', { value: 41 * 1024 * 1024 });

      await finishRecording(wrapper, oversizedFile);
      await bottomPanel(wrapper).onSend();

      expect(bottomPanel(wrapper).isSendDisabled).toBe(true);
      expect(dispatch).not.toHaveBeenCalledWith(
        'createPendingMessageAndSend',
        expect.anything()
      );
      wrapper.unmount();
    });

    it('stays disabled when only another file is attached', async () => {
      vi.spyOn(DirectUpload.prototype, 'create').mockImplementation(() => {});
      const { wrapper } = mountWith({ inbox, globalConfig: directUploads });
      const image = new File(['image'], 'photo.png', { type: 'image/png' });

      await finishRecording(wrapper, voiceFile);
      wrapper.vm.attachFile({
        file: { file: image },
        blob: { signed_id: 'signed-image' },
      });
      await vi.waitFor(() => expect(wrapper.vm.attachedFiles).toHaveLength(1));

      expect(bottomPanel(wrapper).isSendDisabled).toBe(true);
      wrapper.unmount();
    });
  });

  describe('uploads that finish after the composer moved on', () => {
    const inbox = {
      channel_type: 'Channel::Whatsapp',
      provider: 'evolution_go',
    };
    const directUploads = { directUploadsEnabled: true };
    const image = new File(['image'], 'photo.png', { type: 'image/png' });
    const voice = new File(['audio'], 'voice.mp3', { type: 'audio/mp3' });
    let pendingUploads;

    const toUpload = file => ({
      name: file.name,
      type: file.type,
      size: file.size,
      file,
    });

    const recordVoice = async wrapper => {
      bottomPanel(wrapper).toggleAudioRecorder();
      await nextTick();
      wrapper
        .findComponent({ name: 'AudioRecorder' })
        .vm.$emit('finishRecord', toUpload(voice));
      await nextTick();
    };

    beforeEach(() => {
      pendingUploads = [];
      vi.spyOn(DirectUpload.prototype, 'create').mockImplementation(callback =>
        pendingUploads.push(callback)
      );
      // Finishes every file read in a microtask, so flushPromises waits for it.
      vi.spyOn(FileReader.prototype, 'readAsDataURL').mockImplementation(
        function finishRead() {
          queueMicrotask(() => this.dispatchEvent(new Event('loadend')));
        }
      );
    });

    afterEach(() => {
      vi.restoreAllMocks();
    });

    it('drops a recording discarded during its upload', async () => {
      const { wrapper } = mountWith({ inbox, globalConfig: directUploads });
      await recordVoice(wrapper);

      bottomPanel(wrapper).toggleAudioRecorder();
      pendingUploads[0](null, { signed_id: 'discarded' });
      await flushPromises();

      expect(wrapper.vm.attachedFiles).toEqual([]);
      wrapper.unmount();
    });

    it('attaches only the new recording when the discarded one finishes later', async () => {
      const { wrapper } = mountWith({ inbox, globalConfig: directUploads });
      await recordVoice(wrapper);
      bottomPanel(wrapper).toggleAudioRecorder();
      await nextTick();
      await recordVoice(wrapper);

      pendingUploads[0](null, { signed_id: 'discarded' });
      await flushPromises();
      expect(bottomPanel(wrapper).isSendDisabled).toBe(true);

      pendingUploads[1](null, { signed_id: 'kept' });
      await flushPromises();
      expect(wrapper.vm.attachedFiles.map(file => file.blobSignedId)).toEqual([
        'kept',
      ]);
      wrapper.unmount();
    });

    it('keeps another file uploading when the recording is discarded', async () => {
      const { wrapper } = mountWith({ inbox, globalConfig: directUploads });
      bottomPanel(wrapper).onFileUpload(toUpload(image));
      await recordVoice(wrapper);

      bottomPanel(wrapper).toggleAudioRecorder();
      pendingUploads[0](null, { signed_id: 'image' });
      await flushPromises();

      expect(wrapper.vm.attachedFiles.map(file => file.blobSignedId)).toEqual([
        'image',
      ]);
      wrapper.unmount();
    });

    it('drops a file when the agent opens another conversation', async () => {
      const { wrapper, store } = mountWith({
        inbox,
        globalConfig: directUploads,
      });
      bottomPanel(wrapper).onFileUpload(toUpload(image));

      store.commit('selectChat', { ...REPLIABLE, id: 2 });
      await nextTick();
      pendingUploads[0](null, { signed_id: 'other-conversation' });
      await flushPromises();

      expect(wrapper.vm.attachedFiles).toEqual([]);
      wrapper.unmount();
    });

    it('drops a private note file when the agent switches to reply', async () => {
      const { wrapper } = mountWith({ inbox, globalConfig: directUploads });
      wrapper.vm.setReplyMode(REPLY_EDITOR_MODES.NOTE);
      await nextTick();
      bottomPanel(wrapper).onFileUpload(toUpload(image));

      wrapper.vm.setReplyMode(REPLY_EDITOR_MODES.REPLY);
      await nextTick();
      pendingUploads[0](null, { signed_id: 'internal-file' });
      await flushPromises();

      expect(wrapper.vm.attachedFiles).toEqual([]);
      wrapper.unmount();
    });

    it('drops a file still being read when the conversation changes', async () => {
      const { wrapper, store } = mountWith({ inbox });

      bottomPanel(wrapper).onFileUpload(toUpload(image));
      store.commit('selectChat', { ...REPLIABLE, id: 2 });
      await flushPromises();

      expect(wrapper.vm.attachedFiles).toEqual([]);
      wrapper.unmount();
    });
  });

  describe('inserting content while a Copilot draft is open', () => {
    it('dismisses the draft and appends the text to the reply', async () => {
      const { wrapper } = mountWith({ chat: REPLIABLE });
      await flushPromises();
      wrapper.vm.message = 'Hello';
      wrapper.vm.copilot.showEditor.value = true;

      emitter.emit(BUS_EVENTS.INSERT_INTO_RICH_EDITOR, 'Thanks for writing');
      await nextTick();

      expect(wrapper.vm.copilot.isActive.value).toBe(false);
      expect(wrapper.vm.message).toBe('Hello\nThanks for writing');
      wrapper.unmount();
    });

    it('keeps the signature after the inserted text', async () => {
      const signature = 'Regards, Agent';
      const { wrapper } = mountWith({
        chat: REPLIABLE,
        inbox: { channel_type: 'Channel::WebWidget' },
        uiSettings: { channel_webwidget_signature_enabled: true },
        signature,
      });
      await flushPromises();
      wrapper.vm.message = appendSignature(
        'Hello',
        signature,
        'Channel::WebWidget'
      );
      wrapper.vm.copilot.showEditor.value = true;

      emitter.emit(BUS_EVENTS.INSERT_INTO_RICH_EDITOR, 'Thanks for writing');
      await nextTick();

      expect(wrapper.vm.message).toBe(
        appendSignature(
          'Hello\nThanks for writing',
          signature,
          'Channel::WebWidget'
        )
      );
      wrapper.unmount();
    });

    it('strips formatting the channel cannot carry', async () => {
      const { wrapper } = mountWith({
        chat: REPLIABLE,
        inbox: { channel_type: 'Channel::Api' },
      });
      await flushPromises();
      wrapper.vm.copilot.showEditor.value = true;

      emitter.emit(
        BUS_EVENTS.INSERT_INTO_RICH_EDITOR,
        'See [the docs](https://example.com) for `details`'
      );
      await nextTick();

      expect(wrapper.vm.message).toBe(
        'See the docs: https://example.com for details'
      );
      wrapper.unmount();
    });

    it('leaves the reply alone when the editor is showing', async () => {
      const { wrapper } = mountWith({ chat: REPLIABLE });
      await flushPromises();
      wrapper.vm.message = 'Hello';

      emitter.emit(BUS_EVENTS.INSERT_INTO_RICH_EDITOR, 'Thanks for writing');
      await nextTick();

      expect(wrapper.vm.message).toBe('Hello');
      wrapper.unmount();
    });
  });
});
