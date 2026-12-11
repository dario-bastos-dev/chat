import { flushPromises, shallowMount } from '@vue/test-utils';
import CampaignCard from '../CampaignCard.vue';
import Button from 'dashboard/components-next/button/Button.vue';

const CAMPAIGN_ID = 5;
const dispatch = vi.fn().mockResolvedValue();

vi.mock('dashboard/composables/store', () => ({
  useStore: () => ({ dispatch }),
}));
vi.mock('dashboard/composables', () => ({ useAlert: vi.fn() }));
vi.mock('vue-i18n', () => ({ useI18n: () => ({ t: key => key }) }));
vi.mock('shared/composables/useMessageFormatter', () => ({
  useMessageFormatter: () => ({ formatMessage: message => message }),
}));

const WHATSAPP_INBOX = {
  name: 'Lite',
  channel_type: 'Channel::Whatsapp',
  provider: 'evolution_go',
};

const mountCard = (status, inbox = WHATSAPP_INBOX) =>
  shallowMount(CampaignCard, {
    props: {
      campaignId: CAMPAIGN_ID,
      title: 'Promo',
      status,
      inbox,
    },
    global: {
      directives: { 'dompurify-html': {} },
      stubs: { CardLayout: { template: '<div><slot /></div>' } },
    },
  });

const STATUS_ACTION_PREFIX = 'CAMPAIGN.STATUS.ACTIONS.';

const statusActions = wrapper =>
  wrapper
    .findAllComponents(Button)
    .map(button => button.attributes('title'))
    .filter(title => title?.startsWith(STATUS_ACTION_PREFIX))
    .map(title => title.replace(STATUS_ACTION_PREFIX, ''));

const statusAction = (wrapper, action) =>
  wrapper
    .findAllComponents(Button)
    .find(
      button =>
        button.attributes('title') === `${STATUS_ACTION_PREFIX}${action}`
    );

describe('CampaignCard status actions', () => {
  beforeEach(() => dispatch.mockClear());

  it.each([
    ['processing', ['PAUSE', 'STOP']],
    ['paused', ['RESUME', 'STOP']],
    ['active', []],
    ['completed', []],
  ])('status=%s offers %j', (status, actions) => {
    expect(statusActions(mountCard(status))).toEqual(actions);
  });

  it('offers nothing while an SMS campaign is sending, since it sends in one pass', () => {
    const smsInbox = { name: 'SMS', channel_type: 'Channel::TwilioSms' };

    expect(statusActions(mountCard('processing', smsInbox))).toEqual([]);
  });

  it('pauses a campaign while it is sending', async () => {
    const wrapper = mountCard('processing');

    statusAction(wrapper, 'PAUSE').vm.$emit('click');
    await flushPromises();

    expect(dispatch).toHaveBeenCalledWith('campaigns/update', {
      id: CAMPAIGN_ID,
      campaign_status: 'paused',
    });
  });

  it('stops a campaign while it is sending', async () => {
    const wrapper = mountCard('processing');

    statusAction(wrapper, 'STOP').vm.$emit('click');
    await flushPromises();

    expect(dispatch).toHaveBeenCalledWith('campaigns/update', {
      id: CAMPAIGN_ID,
      campaign_status: 'completed',
    });
  });
});
