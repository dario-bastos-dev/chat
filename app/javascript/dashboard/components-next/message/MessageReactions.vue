<script setup>
import { computed } from 'vue';
import { useI18n } from 'vue-i18n';

const props = defineProps({
  reactions: { type: Array, required: true },
});

const { t } = useI18n();

// A reaction from the phone carries no agent name, and a contact may have no push name.
const reactorName = reaction => {
  if (reaction.name) return reaction.name;

  return reaction.fromMe
    ? t('CONVERSATION.REACTIONS.BUSINESS')
    : t('CONVERSATION.REACTIONS.CONTACT');
};

// One chip per emoji, in the order each first appeared, naming everyone who picked it.
const groupedReactions = computed(() => {
  const groups = new Map();
  props.reactions.forEach(reaction => {
    const names = groups.get(reaction.emoji) || [];
    groups.set(reaction.emoji, [...names, reactorName(reaction)]);
  });

  return [...groups].map(([emoji, names]) => ({ emoji, names }));
});
</script>

<template>
  <div class="flex flex-wrap gap-1">
    <span
      v-for="reaction in groupedReactions"
      :key="reaction.emoji"
      v-tooltip.top="reaction.names.join(', ')"
      :aria-label="`${reaction.emoji} ${reaction.names.join(', ')}`"
      class="flex items-center h-6 gap-1 px-1.5 text-sm rounded-full bg-n-solid-2 outline outline-1 outline-n-weak"
    >
      <span>{{ reaction.emoji }}</span>
      <span v-if="reaction.names.length > 1" class="text-xs text-n-slate-11">
        {{ reaction.names.length }}
      </span>
    </span>
  </div>
</template>
