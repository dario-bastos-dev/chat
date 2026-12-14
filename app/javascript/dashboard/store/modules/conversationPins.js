import ConversationAPI from '../../api/conversations';
import types from '../mutation-types';

// Pins are personal: the ids are the display ids the current user pinned.
export const state = {
  pinnedIds: [],
};

export const getters = {
  getPinnedIds: $state => $state.pinnedIds,
  isPinned: $state => conversationId =>
    $state.pinnedIds.includes(conversationId),
};

export const actions = {
  get: async ({ commit }) => {
    try {
      const response = await ConversationAPI.getPins();
      commit(types.SET_CONVERSATION_PINS, response.data.payload);
    } catch (error) {
      // Ignore errors so the conversation list keeps working without pins.
    }
  },

  // Both toggles update the list right away and roll back if the request fails.
  pin: async ({ commit, dispatch }, conversationId) => {
    commit(types.ADD_CONVERSATION_PIN, conversationId);
    try {
      await ConversationAPI.pin(conversationId);
      dispatch('conversationSidebarCounts/get', null, { root: true });
    } catch (error) {
      commit(types.REMOVE_CONVERSATION_PIN, conversationId);
      throw error;
    }
  },

  unpin: async ({ commit, dispatch }, conversationId) => {
    commit(types.REMOVE_CONVERSATION_PIN, conversationId);
    try {
      await ConversationAPI.unpin(conversationId);
      dispatch('conversationSidebarCounts/get', null, { root: true });
    } catch (error) {
      commit(types.ADD_CONVERSATION_PIN, conversationId);
      throw error;
    }
  },
};

export const mutations = {
  [types.SET_CONVERSATION_PINS]($state, pinnedIds = []) {
    $state.pinnedIds = pinnedIds;
  },
  [types.ADD_CONVERSATION_PIN]($state, conversationId) {
    if ($state.pinnedIds.includes(conversationId)) return;

    $state.pinnedIds = [...$state.pinnedIds, conversationId];
  },
  [types.REMOVE_CONVERSATION_PIN]($state, conversationId) {
    $state.pinnedIds = $state.pinnedIds.filter(id => id !== conversationId);
  },
};

export default {
  namespaced: true,
  state,
  getters,
  actions,
  mutations,
};
