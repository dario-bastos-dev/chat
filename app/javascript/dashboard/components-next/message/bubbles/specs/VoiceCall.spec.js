import { ref } from 'vue';
import { flushPromises, shallowMount } from '@vue/test-utils';
import { createPinia, setActivePinia } from 'pinia';
import { useAlert } from 'dashboard/composables';
import { VOICE_CALL_PROVIDERS } from 'dashboard/helper/inbox';
import {
  MESSAGE_TYPES,
  VOICE_CALL_DIRECTION,
  VOICE_CALL_STATUS,
} from 'dashboard/components-next/message/constants';
import VoiceCall from '../VoiceCall.vue';

const mocks = vi.hoisted(() => ({
  dispatch: vi.fn(),
  initiateEvolutionGoCall: vi.fn(),
  isEvolutionGoInitiating: null,
  messageContext: null,
}));

vi.mock('vuex', () => ({
  useStore: () => ({
    dispatch: mocks.dispatch,
    getters: {
      getConversationById: () => ({ meta: { assignee: null } }),
      'agents/getAgentById': vi.fn(),
    },
  }),
}));

vi.mock('dashboard/composables/store', () => ({
  useMapGetter: () => ({ value: {} }),
}));

vi.mock('dashboard/composables', () => ({ useAlert: vi.fn() }));

vi.mock('dashboard/composables/useWhatsappCallSession', () => ({
  cleanupWhatsappSession: vi.fn(),
  useWhatsappCallSession: () => ({ initiateOutboundCall: vi.fn() }),
}));

vi.mock(
  'dashboard/composables/useEvolutionGoCallSession',
  async importOriginal => ({
    ...(await importOriginal()),
    useEvolutionGoCallSession: () => ({
      isInitiating: mocks.isEvolutionGoInitiating,
      initiateOutboundCall: mocks.initiateEvolutionGoCall,
    }),
  })
);

vi.mock('dashboard/api/channel/voice/twilioVoiceClient', () => ({
  default: { endClientCall: vi.fn() },
}));

vi.mock('dashboard/composables/useCallSession', () => ({
  useCallActions: () => ({
    activeCall: ref(null),
    hasActiveCall: ref(false),
    isJoining: ref(false),
    joinCall: vi.fn(),
    endCall: vi.fn(),
  }),
}));

vi.mock('dashboard/components-next/message/provider.js', () => ({
  useMessageContext: () => mocks.messageContext,
}));

const mountBubble = () =>
  shallowMount(VoiceCall, {
    global: { stubs: { BaseBubble: { template: '<div><slot /></div>' } } },
  });

describe('VoiceCall bubble of a received Evolution GO call', () => {
  beforeEach(() => {
    setActivePinia(createPinia());
    mocks.isEvolutionGoInitiating = ref(false);
    mocks.initiateEvolutionGoCall.mockResolvedValue({ id: 7 });
    mocks.messageContext = {
      call: ref({
        status: VOICE_CALL_STATUS.NO_ANSWER,
        direction: VOICE_CALL_DIRECTION.INCOMING,
        provider: VOICE_CALL_PROVIDERS.EVOLUTION_GO,
      }),
      attachments: ref([]),
      contentAttributes: ref({}),
      conversationId: ref(61),
      currentUserId: ref(1),
      inboxId: ref(3),
      sender: ref({ id: 99, phoneNumber: '+5527999990000' }),
      messageType: ref(MESSAGE_TYPES.INCOMING),
    };
  });

  it('dials through Evolution GO, not through Twilio', async () => {
    const wrapper = mountBubble();

    await wrapper.get('button').trigger('click');
    await flushPromises();

    expect(mocks.initiateEvolutionGoCall).toHaveBeenCalledWith({
      conversationId: 61,
      inboxId: 3,
    });
    expect(mocks.dispatch).not.toHaveBeenCalled();
    expect(useAlert).not.toHaveBeenCalled();
  });

  // EvoGO dials the conversation's WhatsApp identity, which may be a LID.
  it('offers the call back to a contact whose phone number is hidden', () => {
    mocks.messageContext.sender = ref({ id: 99, phoneNumber: null });

    expect(mountBubble().find('button').exists()).toBe(true);
  });

  it('tells the agent why the call could not be placed', async () => {
    mocks.initiateEvolutionGoCall.mockRejectedValue({
      response: { data: { error: 'WhatsApp disconnected' } },
    });
    const wrapper = mountBubble();

    await wrapper.get('button').trigger('click');
    await flushPromises();

    expect(useAlert).toHaveBeenCalledWith('WhatsApp disconnected');
  });

  it('says a call was answered on the phone, with nothing to call back', () => {
    mocks.messageContext.call = ref({
      status: VOICE_CALL_STATUS.COMPLETED,
      direction: VOICE_CALL_DIRECTION.INCOMING,
      provider: VOICE_CALL_PROVIDERS.EVOLUTION_GO,
      endReason: 'accepted_elsewhere',
    });

    const wrapper = mountBubble();

    expect(wrapper.text()).toContain('CONVERSATION.VOICE_CALL.INCOMING_CALL');
    expect(wrapper.text()).toContain(
      'CONVERSATION.VOICE_CALL.ANSWERED_ON_PHONE'
    );
    expect(wrapper.find('button').exists()).toBe(false);
  });

  it('disables the button while a call is being dialed', () => {
    mocks.isEvolutionGoInitiating = ref(true);

    expect(mountBubble().get('button').attributes('disabled')).toBeDefined();
  });
});
