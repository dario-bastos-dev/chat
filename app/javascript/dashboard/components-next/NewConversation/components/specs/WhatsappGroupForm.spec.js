import { flushPromises, shallowMount } from '@vue/test-utils';
import Button from 'dashboard/components-next/button/Button.vue';
import InlineInput from 'dashboard/components-next/inline-input/InlineInput.vue';
import GroupMembersInput from 'dashboard/components-next/whatsapp/group/GroupMembersInput.vue';
import GroupInviteList from 'dashboard/components-next/whatsapp/group/GroupInviteList.vue';
import WhatsappGroupForm from '../WhatsappGroupForm.vue';

const { push, createWhatsappGroup, useAlert } = vi.hoisted(() => ({
  push: vi.fn(),
  createWhatsappGroup: vi.fn(),
  useAlert: vi.fn(),
}));

vi.mock('vue-i18n', () => ({ useI18n: () => ({ t: key => key }) }));
vi.mock('vue-router', () => ({ useRouter: () => ({ push }) }));
vi.mock('dashboard/composables', () => ({ useAlert }));
vi.mock('dashboard/api/inboxes', () => ({ default: { createWhatsappGroup } }));

const inboxes = [{ id: 3, name: 'Vendas' }];

const mountForm = () => shallowMount(WhatsappGroupForm, { props: { inboxes } });

const clickCreate = async wrapper => {
  await wrapper
    .findAllComponents(Button)
    .find(
      button => button.props('label') === 'CONVERSATION.WHATSAPP_GROUP.CREATE'
    )
    .vm.$emit('click');
  await flushPromises();
};

const fillIn = async wrapper => {
  await wrapper
    .findAllComponents(InlineInput)[0]
    .vm.$emit('update:modelValue', ' Obra ABC ');
  await wrapper
    .findComponent(GroupMembersInput)
    .vm.$emit('update:modelValue', ['+5527998999017']);
};

describe('WhatsappGroupForm', () => {
  beforeEach(() => vi.clearAllMocks());

  it('does not ask for a group without a name and members', async () => {
    const wrapper = mountForm();

    await clickCreate(wrapper);

    expect(createWhatsappGroup).not.toHaveBeenCalled();
  });

  it('creates the group on the chosen inbox and opens it', async () => {
    createWhatsappGroup.mockResolvedValue({ data: { id: 9, not_added: [] } });
    const wrapper = mountForm();
    await fillIn(wrapper);

    await clickCreate(wrapper);

    expect(createWhatsappGroup).toHaveBeenCalledWith(3, {
      name: 'Obra ABC',
      participants: ['+5527998999017'],
      description: '',
      message: '',
    });
    expect(push).toHaveBeenCalledWith({
      name: 'inbox_conversation',
      params: { conversation_id: 9 },
    });
    expect(wrapper.emitted('created')).toBeTruthy();
  });

  it('lists who WhatsApp kept out instead of leaving right away', async () => {
    createWhatsappGroup.mockResolvedValue({
      data: { id: 9, not_added: ['+5511988887777'] },
    });
    const wrapper = mountForm();
    await fillIn(wrapper);

    await clickCreate(wrapper);

    const inviteList = wrapper.findComponent(GroupInviteList);
    expect(inviteList.props()).toEqual({
      conversationId: 9,
      phoneNumbers: ['+5511988887777'],
    });
    expect(push).not.toHaveBeenCalled();
  });

  it('shows the reason the server gave when the group is refused', async () => {
    createWhatsappGroup.mockRejectedValue({
      response: { data: { message: 'Groups are turned off for this inbox.' } },
    });
    const wrapper = mountForm();
    await fillIn(wrapper);

    await clickCreate(wrapper);

    expect(useAlert).toHaveBeenCalledWith(
      'Groups are turned off for this inbox.'
    );
    expect(wrapper.emitted('created')).toBeFalsy();
  });
});
