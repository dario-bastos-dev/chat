<script setup>
import { ref, computed } from 'vue';
import { useI18n } from 'vue-i18n';
import { debounce } from '@chatwoot/utils';
import { INPUT_TYPES } from 'dashboard/components-next/taginput/helper/tagInputHelper.js';
import { createContactSearcher } from 'dashboard/components-next/NewConversation/helpers/composeConversationHelper';

import TagInput from 'dashboard/components-next/taginput/TagInput.vue';

defineProps({
  hasError: { type: Boolean, default: false },
});

// The phone numbers of the people to put in the group, as picked from the contacts or typed in
// full international form.
const members = defineModel({ type: Array, default: () => [] });

const MIN_SEARCH_LENGTH = 2;
// The same pause the new conversation composer waits for before searching.
const SEARCH_DELAY = 400;

const { t } = useI18n();
const searchContacts = createContactSearcher();

const contacts = ref([]);
const isSearching = ref(false);
const showDropdown = ref(false);
const inputType = ref(INPUT_TYPES.TEXT);

// Only someone with a phone number can be in a WhatsApp group.
const menuItems = computed(() =>
  contacts.value
    .filter(contact => contact.phoneNumber)
    .filter(contact => !members.value.includes(contact.phoneNumber))
    .map(contact => ({
      label: `${contact.name} (${contact.phoneNumber})`,
      value: contact.id,
      phoneNumber: contact.phoneNumber,
      thumbnail: { name: contact.name, src: contact.thumbnail },
      action: 'contact',
    }))
);

const search = debounce(
  async value => {
    try {
      const results = await searchContacts(value);
      // null means a newer search took over this one.
      if (results === null) return;
      contacts.value = results;
    } catch {
      contacts.value = [];
    }
    isSearching.value = false;
  },
  SEARCH_DELAY,
  false
);

const handleInput = value => {
  // A leading + is a number being typed, anything else a contact being looked up.
  inputType.value = value.startsWith('+') ? INPUT_TYPES.TEL : INPUT_TYPES.TEXT;
  showDropdown.value = value.trim().length >= MIN_SEARCH_LENGTH;
  isSearching.value = true;
  search(value);
};
</script>

<template>
  <TagInput
    v-model="members"
    :placeholder="t('CONVERSATION.WHATSAPP_GROUP.MEMBERS_PLACEHOLDER')"
    :menu-items="menuItems"
    :show-dropdown="showDropdown"
    :is-loading="isSearching"
    :type="inputType"
    skip-label-dedup
    class="flex-1 min-h-7"
    :class="{
      '[&_input]:placeholder:!text-n-ruby-9': hasError && !members.length,
    }"
    @input="handleInput"
    @on-click-outside="showDropdown = false"
  />
</template>
