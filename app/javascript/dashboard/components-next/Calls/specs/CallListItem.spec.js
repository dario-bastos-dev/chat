import { shallowMount } from '@vue/test-utils';
import {
  VOICE_CALL_DIRECTION,
  VOICE_CALL_STATUS,
} from 'dashboard/components-next/message/constants';
import CallListItem from '../CallListItem.vue';

vi.mock('vue-router', () => ({
  useRoute: () => ({ params: { accountId: '1' } }),
}));

const mountRow = call =>
  shallowMount(CallListItem, {
    props: {
      call: {
        id: 7,
        status: VOICE_CALL_STATUS.COMPLETED,
        direction: VOICE_CALL_DIRECTION.INBOUND,
        createdAt: 1765700000,
        contact: { name: 'Maria' },
        conversation: { displayId: 61 },
        inbox: { name: 'WhatsApp', channelType: 'Channel::Whatsapp' },
        agent: null,
        ...call,
      },
    },
    global: {
      directives: { tooltip: () => {} },
      stubs: { RouterLink: { template: '<a><slot /></a>' } },
    },
  });

describe('CallListItem', () => {
  it('says a received call was answered on the phone', () => {
    const text = mountRow({ endReason: 'accepted_elsewhere' }).text();

    expect(text).toContain('CALLS_PAGE.ROW.ANSWERED_ON_PHONE');
  });

  // The agent took the call in the dashboard, but the phone answered it first.
  it('does not credit an agent with a call answered on the phone', () => {
    const text = mountRow({
      endReason: 'accepted_elsewhere',
      agent: { name: 'Joana' },
    }).text();

    expect(text).toContain('CALLS_PAGE.ROW.ANSWERED_ON_PHONE');
    expect(text).not.toContain('Joana');
  });

  it('credits the agent who answered in the dashboard', () => {
    const text = mountRow({
      endReason: 'agent_hangup',
      agent: { name: 'Joana' },
    }).text();

    expect(text).toContain('CALLS_PAGE.ROW.PICKED_BY');
    expect(text).toContain('Joana');
  });
});
