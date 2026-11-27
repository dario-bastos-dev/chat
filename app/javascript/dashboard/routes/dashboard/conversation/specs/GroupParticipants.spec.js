import { shallowMount } from '@vue/test-utils';
import Button from 'dashboard/components-next/button/Button.vue';
import GroupParticipants from '../GroupParticipants.vue';

vi.mock('vue-i18n', () => ({
  useI18n: () => ({ t: key => key }),
}));

vi.mock('dashboard/composables/useGroupParticipantConversation', () => ({
  useGroupParticipantConversation: () => ({
    isOpening: false,
    openPrivateConversation: vi.fn(),
  }),
}));

const ADD_MEMBERS = 'CONVERSATION.WHATSAPP_GROUP.ADD_MEMBERS';
const businessPhone = '+5527999990000';
const member = {
  jid: '2704@lid',
  phone: '5527998999017@s.whatsapp.net',
  admin: false,
};

const mountPanel = props =>
  shallowMount(GroupParticipants, {
    props: {
      conversationId: 1,
      businessPhone,
      groupsEnabled: true,
      participants: [member],
      ...props,
    },
  });

const hasAddButton = wrapper =>
  wrapper
    .findAllComponents(Button)
    .some(button => button.props('label') === ADD_MEMBERS);

const business = admin => ({
  jid: '5527999990000@s.whatsapp.net',
  phone: '5527999990000@s.whatsapp.net',
  admin,
});

describe('GroupParticipants', () => {
  it('offers adding members when the number is an admin of the group', () => {
    const wrapper = mountPanel({ participants: [business(true), member] });

    expect(hasAddButton(wrapper)).toBe(true);
  });

  it('hides it when only admins can add people and the number is not one', () => {
    const wrapper = mountPanel({
      participants: [business(false), member],
      memberAddMode: 'admin_add',
    });

    expect(hasAddButton(wrapper)).toBe(false);
  });

  // Groups stored before the add mode was recorded keep their roster until it changes again.
  it('leaves it to WhatsApp when the group has not reported who can add people', () => {
    const wrapper = mountPanel({ participants: [business(false), member] });

    expect(hasAddButton(wrapper)).toBe(true);
  });

  it('offers it to a plain member when the group lets every member add people', () => {
    const wrapper = mountPanel({
      participants: [business(false), member],
      memberAddMode: 'all_member_add',
    });

    expect(hasAddButton(wrapper)).toBe(true);
  });

  it('leaves it to WhatsApp when the roster does not list the number', () => {
    const wrapper = mountPanel({ participants: [member] });

    expect(hasAddButton(wrapper)).toBe(true);
  });

  it('hides it when the inbox has groups turned off', () => {
    const wrapper = mountPanel({
      participants: [business(true), member],
      groupsEnabled: false,
    });

    expect(hasAddButton(wrapper)).toBe(false);
  });
});
