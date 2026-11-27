<script setup>
import { ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useRouter } from 'vue-router';
import { parsePhoneNumber } from 'libphonenumber-js';
import { useAlert } from 'dashboard/composables';
import ConversationAPI from 'dashboard/api/inbox/conversation';

import Button from 'dashboard/components-next/button/Button.vue';

// The people WhatsApp kept out of a group, usually through their privacy settings. Each one can
// be sent the invite link privately, but only when the agent asks: messaging someone who does not
// have the number saved counts against it.
const props = defineProps({
  conversationId: { type: [Number, String], required: true },
  phoneNumbers: { type: Array, required: true },
});

const { t } = useI18n();
const router = useRouter();

const sending = ref({});
// The private conversation each invite went out in, by phone number.
const sent = ref({});

const formatPhone = phoneNumber =>
  parsePhoneNumber(phoneNumber)?.formatInternational() ?? phoneNumber;

const sendInvite = async phoneNumber => {
  sending.value = { ...sending.value, [phoneNumber]: true };
  try {
    const { data } = await ConversationAPI.sendGroupInvite({
      conversationId: props.conversationId,
      phoneNumber,
    });
    sent.value = { ...sent.value, [phoneNumber]: data.id };
  } catch (error) {
    useAlert(
      error?.response?.data?.message ||
        t('CONVERSATION.WHATSAPP_GROUP.INVITE_ERROR')
    );
  } finally {
    sending.value = { ...sending.value, [phoneNumber]: false };
  }
};

const openConversation = conversationId => {
  router.push({
    name: 'inbox_conversation',
    params: { conversation_id: conversationId },
  });
};
</script>

<template>
  <div class="flex flex-col gap-2">
    <p class="text-sm text-n-slate-11">
      {{ t('CONVERSATION.WHATSAPP_GROUP.NOT_ADDED_DESCRIPTION') }}
    </p>
    <ul class="flex flex-col gap-1">
      <li
        v-for="phoneNumber in phoneNumbers"
        :key="phoneNumber"
        class="flex items-center gap-2 px-2 py-1 rounded-lg bg-n-alpha-1"
      >
        <span class="flex-1 min-w-0 text-sm truncate text-n-slate-12">
          {{ formatPhone(phoneNumber) }}
        </span>
        <Button
          v-if="sent[phoneNumber]"
          :label="t('CONVERSATION.WHATSAPP_GROUP.INVITE_SENT')"
          icon="i-lucide-check"
          variant="ghost"
          color="slate"
          size="xs"
          @click="openConversation(sent[phoneNumber])"
        />
        <Button
          v-else
          :label="t('CONVERSATION.WHATSAPP_GROUP.SEND_INVITE')"
          icon="i-lucide-send"
          variant="faded"
          color="blue"
          size="xs"
          :is-loading="sending[phoneNumber]"
          :disabled="sending[phoneNumber]"
          @click="sendInvite(phoneNumber)"
        />
      </li>
    </ul>
  </div>
</template>
