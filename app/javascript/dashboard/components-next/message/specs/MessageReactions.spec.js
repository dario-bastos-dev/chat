import { mount } from '@vue/test-utils';
import MessageReactions from '../MessageReactions.vue';

const chipLabels = wrapper =>
  wrapper.findAll('[aria-label]').map(chip => chip.attributes('aria-label'));

describe('MessageReactions', () => {
  it('groups the reactions by emoji and counts them', () => {
    const wrapper = mount(MessageReactions, {
      props: {
        reactions: [
          { emoji: '👍', fromMe: false, authorJid: 'a', name: 'Alex' },
          { emoji: '❤️', fromMe: false, authorJid: 'b', name: 'Bia' },
          { emoji: '👍', fromMe: true, name: 'Ana' },
        ],
      },
    });

    expect(chipLabels(wrapper)).toEqual(['👍 Alex, Ana', '❤️ Bia']);
    expect(wrapper.text()).toContain('2');
  });

  it('names the business and the contact when the reaction has no name', () => {
    const wrapper = mount(MessageReactions, {
      props: {
        reactions: [
          { emoji: '🙏', fromMe: true },
          { emoji: '😂', fromMe: false },
        ],
      },
    });

    expect(chipLabels(wrapper)).toEqual([
      '🙏 CONVERSATION.REACTIONS.BUSINESS',
      '😂 CONVERSATION.REACTIONS.CONTACT',
    ]);
  });
});
