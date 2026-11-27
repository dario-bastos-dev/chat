import { flushPromises, shallowMount } from '@vue/test-utils';
import Button from 'dashboard/components-next/button/Button.vue';
import GroupInviteList from '../GroupInviteList.vue';

const { push, sendGroupInvite, useAlert } = vi.hoisted(() => ({
  push: vi.fn(),
  sendGroupInvite: vi.fn(),
  useAlert: vi.fn(),
}));

vi.mock('vue-i18n', () => ({ useI18n: () => ({ t: key => key }) }));
vi.mock('vue-router', () => ({ useRouter: () => ({ push }) }));
vi.mock('dashboard/composables', () => ({ useAlert }));
vi.mock('dashboard/api/inbox/conversation', () => ({
  default: { sendGroupInvite },
}));

const mountList = () =>
  shallowMount(GroupInviteList, {
    props: { conversationId: 7, phoneNumbers: ['+5511988887777'] },
  });

const buttonLabeled = (wrapper, label) =>
  wrapper
    .findAllComponents(Button)
    .find(button => button.props('label') === label);

describe('GroupInviteList', () => {
  beforeEach(() => vi.clearAllMocks());

  it('sends nothing until the agent asks', () => {
    mountList();

    expect(sendGroupInvite).not.toHaveBeenCalled();
  });

  it('sends the invite to the number the agent picked', async () => {
    sendGroupInvite.mockResolvedValue({ data: { id: 42 } });
    const wrapper = mountList();

    await buttonLabeled(
      wrapper,
      'CONVERSATION.WHATSAPP_GROUP.SEND_INVITE'
    ).vm.$emit('click');
    await flushPromises();

    expect(sendGroupInvite).toHaveBeenCalledWith({
      conversationId: 7,
      phoneNumber: '+5511988887777',
    });
  });

  it('takes the agent to the private conversation the invite went out in', async () => {
    sendGroupInvite.mockResolvedValue({ data: { id: 42 } });
    const wrapper = mountList();
    await buttonLabeled(
      wrapper,
      'CONVERSATION.WHATSAPP_GROUP.SEND_INVITE'
    ).vm.$emit('click');
    await flushPromises();

    await buttonLabeled(
      wrapper,
      'CONVERSATION.WHATSAPP_GROUP.INVITE_SENT'
    ).vm.$emit('click');

    expect(push).toHaveBeenCalledWith({
      name: 'inbox_conversation',
      params: { conversation_id: 42 },
    });
  });

  it('shows the reason the server gave when the invite fails', async () => {
    sendGroupInvite.mockRejectedValue({
      response: { data: { message: 'Alex is blocked' } },
    });
    const wrapper = mountList();

    await buttonLabeled(
      wrapper,
      'CONVERSATION.WHATSAPP_GROUP.SEND_INVITE'
    ).vm.$emit('click');
    await flushPromises();

    expect(useAlert).toHaveBeenCalledWith('Alex is blocked');
    expect(
      buttonLabeled(wrapper, 'CONVERSATION.WHATSAPP_GROUP.SEND_INVITE')
    ).toBeTruthy();
  });
});
