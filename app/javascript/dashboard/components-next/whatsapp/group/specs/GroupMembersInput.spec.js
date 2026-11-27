import { shallowMount } from '@vue/test-utils';
import TagInput from 'dashboard/components-next/taginput/TagInput.vue';
import GroupMembersInput from '../GroupMembersInput.vue';

const { searchContacts } = vi.hoisted(() => ({
  searchContacts: vi.fn(() => Promise.resolve([])),
}));

vi.mock('vue-i18n', () => ({ useI18n: () => ({ t: key => key }) }));
vi.mock(
  'dashboard/components-next/NewConversation/helpers/composeConversationHelper',
  () => ({ createContactSearcher: () => searchContacts })
);

const SEARCH_DELAY = 400;

const type = async (wrapper, value) => {
  await wrapper.findComponent(TagInput).vm.$emit('input', value);
};

describe('GroupMembersInput', () => {
  beforeEach(() => {
    vi.clearAllMocks();
    vi.useFakeTimers();
  });

  afterEach(() => {
    vi.useRealTimers();
  });

  it('searches the contacts once the agent stops typing, for what was typed last', async () => {
    const wrapper = shallowMount(GroupMembersInput);

    await type(wrapper, 'Fe');
    await type(wrapper, 'Fer');
    await type(wrapper, 'Fern');
    expect(searchContacts).not.toHaveBeenCalled();

    vi.advanceTimersByTime(SEARCH_DELAY);

    expect(searchContacts).toHaveBeenCalledTimes(1);
    expect(searchContacts).toHaveBeenCalledWith('Fern');
  });

  it('switches to a phone input as soon as a number is being typed', async () => {
    const wrapper = shallowMount(GroupMembersInput);

    await type(wrapper, '+55');

    expect(wrapper.findComponent(TagInput).props('type')).toBe('tel');
  });
});
