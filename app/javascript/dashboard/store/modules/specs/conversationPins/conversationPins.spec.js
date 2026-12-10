import axios from 'axios';
import { actions, getters, mutations } from '../../conversationPins';
import types from '../../../mutation-types';

const commit = vi.fn();
const dispatch = vi.fn();
global.axios = axios;
vi.mock('axios');

describe('conversationPins', () => {
  beforeEach(() => {
    commit.mockClear();
    dispatch.mockClear();
  });

  describe('#get', () => {
    it('commits the pinned conversation ids', async () => {
      axios.get.mockResolvedValue({ data: { payload: [3, 7] } });

      await actions.get({ commit });

      expect(commit).toHaveBeenCalledWith(types.SET_CONVERSATION_PINS, [3, 7]);
    });

    it('ignores API errors', async () => {
      axios.get.mockRejectedValue({ message: 'Incorrect header' });

      await actions.get({ commit });

      expect(commit).not.toHaveBeenCalled();
    });
  });

  describe('#pin', () => {
    it('adds the pin and refreshes the sidebar counts', async () => {
      axios.post.mockResolvedValue({});

      await actions.pin({ commit, dispatch }, 3);

      expect(axios.post).toHaveBeenCalledWith(
        expect.stringMatching(/conversations\/3\/pin$/)
      );
      expect(commit.mock.calls).toEqual([[types.ADD_CONVERSATION_PIN, 3]]);
      expect(dispatch).toHaveBeenCalledWith(
        'conversationSidebarCounts/get',
        null,
        { root: true }
      );
    });

    it('rolls the pin back when the request fails', async () => {
      axios.post.mockRejectedValue(new Error('failed'));

      await expect(actions.pin({ commit, dispatch }, 3)).rejects.toThrow(
        'failed'
      );

      expect(commit.mock.calls).toEqual([
        [types.ADD_CONVERSATION_PIN, 3],
        [types.REMOVE_CONVERSATION_PIN, 3],
      ]);
      expect(dispatch).not.toHaveBeenCalled();
    });
  });

  describe('#unpin', () => {
    it('removes the pin and refreshes the sidebar counts', async () => {
      axios.delete.mockResolvedValue({});

      await actions.unpin({ commit, dispatch }, 3);

      expect(axios.delete).toHaveBeenCalledWith(
        expect.stringMatching(/conversations\/3\/pin$/)
      );
      expect(commit.mock.calls).toEqual([[types.REMOVE_CONVERSATION_PIN, 3]]);
      expect(dispatch).toHaveBeenCalledWith(
        'conversationSidebarCounts/get',
        null,
        { root: true }
      );
    });

    it('restores the pin when the request fails', async () => {
      axios.delete.mockRejectedValue(new Error('failed'));

      await expect(actions.unpin({ commit, dispatch }, 3)).rejects.toThrow(
        'failed'
      );

      expect(commit.mock.calls).toEqual([
        [types.REMOVE_CONVERSATION_PIN, 3],
        [types.ADD_CONVERSATION_PIN, 3],
      ]);
    });
  });

  describe('mutations', () => {
    it('adds a pin only once and removes it', () => {
      const state = { pinnedIds: [1] };

      mutations[types.ADD_CONVERSATION_PIN](state, 2);
      mutations[types.ADD_CONVERSATION_PIN](state, 2);
      expect(state.pinnedIds).toEqual([1, 2]);

      mutations[types.REMOVE_CONVERSATION_PIN](state, 1);
      expect(state.pinnedIds).toEqual([2]);
    });
  });

  describe('getters', () => {
    it('tells whether a conversation is pinned', () => {
      const state = { pinnedIds: [4] };

      expect(getters.isPinned(state)(4)).toBe(true);
      expect(getters.isPinned(state)(5)).toBe(false);
    });
  });
});
