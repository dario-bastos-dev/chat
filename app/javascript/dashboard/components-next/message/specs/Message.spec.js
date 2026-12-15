import { shallowMount } from '@vue/test-utils';
import Message from '../Message.vue';
import ContextMenu from 'dashboard/modules/conversations/components/MessageContextMenu.vue';
import MessageReactions from '../MessageReactions.vue';
import { MESSAGE_STATUS, MESSAGE_TYPES } from '../constants';

const inboxes = vi.hoisted(() => ({ current: {} }));

vi.mock('dashboard/composables/store', async () => {
  const { computed } = await import('vue');
  const getters = {
    'inboxes/getInbox': () => inboxes.current,
    getMessageTranslationState: () => ({}),
    getAutoTranslate: {},
  };
  return { useMapGetter: key => computed(() => getters[key]) };
});
vi.mock('vue-router', () => ({ useRoute: () => ({ query: {} }) }));
vi.mock('dashboard/composables/useTranslations', async () => {
  const { ref } = await import('vue');
  return {
    useTranslations: () => ({
      hasTranslations: ref(false),
      translationContent: ref(''),
    }),
  };
});

const EVOLUTION_GO_INBOX = {
  channel_type: 'Channel::Whatsapp',
  provider: 'evolution_go',
};

const mountMessage = (
  { inbox = EVOLUTION_GO_INBOX, ...props } = {},
  global = {}
) => {
  inboxes.current = inbox;
  return shallowMount(Message, {
    global,
    props: {
      id: 1,
      messageType: MESSAGE_TYPES.INCOMING,
      status: MESSAGE_STATUS.SENT,
      content: 'oi',
      conversationId: 2,
      createdAt: 1_700_000_000,
      currentUserId: 3,
      inboxId: 4,
      sourceId: 'wamid-1',
      ...props,
    },
  });
};

const enabledOptions = options =>
  mountMessage(options).findComponent(ContextMenu).props('enabledOptions');

describe('Message', () => {
  describe('reacting', () => {
    it('is offered on messages delivered through Evolution GO', () => {
      expect(enabledOptions().react).toBe(true);
      expect(
        enabledOptions({ messageType: MESSAGE_TYPES.OUTGOING }).react
      ).toBe(true);
    });

    it('is not offered on private notes', () => {
      expect(
        enabledOptions({
          messageType: MESSAGE_TYPES.OUTGOING,
          private: true,
        }).react
      ).toBe(false);
    });

    it('is not offered before WhatsApp delivered the message', () => {
      expect(enabledOptions({ sourceId: '' }).react).toBe(false);
      expect(enabledOptions({ status: MESSAGE_STATUS.PROGRESS }).react).toBe(
        false
      );
      expect(enabledOptions({ status: MESSAGE_STATUS.FAILED }).react).toBe(
        false
      );
    });

    it('is not offered on deleted messages', () => {
      expect(
        enabledOptions({ contentAttributes: { deleted: true } }).react
      ).toBe(false);
    });

    it('is not offered on other inboxes', () => {
      const cloudInbox = {
        channel_type: 'Channel::Whatsapp',
        provider: 'whatsapp_cloud',
      };

      expect(enabledOptions({ inbox: cloudInbox }).react).toBe(false);
    });
  });

  describe('reactions under the bubble', () => {
    const reactions = [{ emoji: '👍', fromMe: false, name: 'Alex' }];

    it('shows the reactions of the message', () => {
      const wrapper = mountMessage({ contentAttributes: { reactions } });

      expect(
        wrapper.findComponent(MessageReactions).props('reactions')
      ).toEqual(reactions);
    });

    it('hides them once the message is deleted', () => {
      const wrapper = mountMessage({
        contentAttributes: { reactions, deleted: true },
      });

      expect(wrapper.findComponent(MessageReactions).exists()).toBe(false);
    });
  });

  describe('sent outside the dashboard', () => {
    const avatarTooltip = inbox => {
      const tooltip = vi.fn();
      mountMessage(
        {
          inbox,
          messageType: MESSAGE_TYPES.OUTGOING,
          contentAttributes: { externalEcho: true },
        },
        { directives: { tooltip: (_, { value }) => tooltip(value) } }
      );
      return tooltip;
    };

    it.each(['evolution', 'evolution_go'])(
      'says it came from WhatsApp on the %s provider',
      provider => {
        expect(
          avatarTooltip({ ...EVOLUTION_GO_INBOX, provider })
        ).toHaveBeenCalledWith('CONVERSATION.SENT_FROM_WHATSAPP');
      }
    );

    it('keeps the message window advisory on the official provider', () => {
      expect(
        avatarTooltip({ ...EVOLUTION_GO_INBOX, provider: 'whatsapp_cloud' })
      ).toHaveBeenCalledWith('CONVERSATION.NATIVE_APP_ADVISORY');
    });
  });
});
