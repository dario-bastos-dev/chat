import { flushPromises, shallowMount } from '@vue/test-utils';
import GroupMembersInput from 'dashboard/components-next/whatsapp/group/GroupMembersInput.vue';
import GroupInviteList from 'dashboard/components-next/whatsapp/group/GroupInviteList.vue';
import AddGroupParticipantsDialog from '../AddGroupParticipantsDialog.vue';

const { addGroupParticipants, useAlert, close } = vi.hoisted(() => ({
  addGroupParticipants: vi.fn(),
  useAlert: vi.fn(),
  close: vi.fn(),
}));

vi.mock('vue-i18n', () => ({
  useI18n: () => ({
    t: (key, named) => (named ? `${key}:${named.count}` : key),
  }),
}));
vi.mock('dashboard/composables', () => ({ useAlert }));
vi.mock('dashboard/api/inbox/conversation', () => ({
  default: { addGroupParticipants },
}));

const DialogStub = {
  emits: ['confirm'],
  methods: { open: vi.fn(), close },
  template: '<div><slot /></div>',
};

const mountDialog = () =>
  shallowMount(AddGroupParticipantsDialog, {
    props: { conversationId: 7 },
    global: { stubs: { Dialog: DialogStub } },
  });

const addMembers = async (wrapper, members) => {
  await wrapper
    .findComponent(GroupMembersInput)
    .vm.$emit('update:modelValue', members);
  await wrapper.findComponent(DialogStub).vm.$emit('confirm');
  await flushPromises();
};

describe('AddGroupParticipantsDialog', () => {
  beforeEach(() => vi.clearAllMocks());

  it('adds the picked numbers to the group and closes', async () => {
    addGroupParticipants.mockResolvedValue({
      data: { added: ['+5527998999017'], already_members: [], not_added: [] },
    });
    const wrapper = mountDialog();

    await addMembers(wrapper, ['+5527998999017']);

    expect(addGroupParticipants).toHaveBeenCalledWith({
      conversationId: 7,
      participants: ['+5527998999017'],
    });
    expect(useAlert).toHaveBeenCalledWith(
      'CONVERSATION.WHATSAPP_GROUP.MEMBERS_ADDED:1'
    );
    expect(close).toHaveBeenCalled();
  });

  it('says who was already in the group instead of counting them as added', async () => {
    addGroupParticipants.mockResolvedValue({
      data: { added: [], already_members: ['+5527998999017'], not_added: [] },
    });
    const wrapper = mountDialog();

    await addMembers(wrapper, ['+5527998999017']);

    expect(useAlert).toHaveBeenCalledWith(
      'CONVERSATION.WHATSAPP_GROUP.ALREADY_MEMBERS:1'
    );
    expect(useAlert).not.toHaveBeenCalledWith(
      expect.stringContaining('MEMBERS_ADDED')
    );
  });

  it('lists who WhatsApp kept out so they can be invited', async () => {
    addGroupParticipants.mockResolvedValue({
      data: { added: [], already_members: [], not_added: ['+5511988887777'] },
    });
    const wrapper = mountDialog();

    await addMembers(wrapper, ['+5511988887777']);

    expect(
      wrapper.findComponent(GroupInviteList).props('phoneNumbers')
    ).toEqual(['+5511988887777']);
    expect(close).not.toHaveBeenCalled();
  });
});
