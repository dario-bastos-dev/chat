<script setup>
import { ref, computed } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import ConversationAPI from 'dashboard/api/inbox/conversation';

import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import GroupMembersInput from 'dashboard/components-next/whatsapp/group/GroupMembersInput.vue';
import GroupInviteList from 'dashboard/components-next/whatsapp/group/GroupInviteList.vue';

// Adds people to a WhatsApp group from its conversation. The members panel catches up through the
// conversation update the server broadcasts, so all that is left here is who WhatsApp kept out.
const props = defineProps({
  conversationId: { type: [Number, String], required: true },
});

const { t } = useI18n();

const dialogRef = ref(null);
const members = ref([]);
const isAdding = ref(false);
const notAdded = ref([]);

const hasResult = computed(() => notAdded.value.length > 0);

const open = () => {
  members.value = [];
  notAdded.value = [];
  dialogRef.value?.open();
};

const close = () => {
  dialogRef.value?.close();
};

const addMembers = async () => {
  if (hasResult.value) {
    close();
    return;
  }
  if (!members.value.length) return;

  isAdding.value = true;
  try {
    const { data } = await ConversationAPI.addGroupParticipants({
      conversationId: props.conversationId,
      participants: members.value,
    });
    if (data.added.length) {
      useAlert(
        t(
          'CONVERSATION.WHATSAPP_GROUP.MEMBERS_ADDED',
          { count: data.added.length },
          data.added.length
        )
      );
    }
    if (data.already_members.length) {
      useAlert(
        t(
          'CONVERSATION.WHATSAPP_GROUP.ALREADY_MEMBERS',
          { count: data.already_members.length },
          data.already_members.length
        )
      );
    }
    if (data.not_added.length) {
      notAdded.value = data.not_added;
    } else {
      close();
    }
  } catch (error) {
    useAlert(
      error?.response?.data?.message ||
        t('CONVERSATION.WHATSAPP_GROUP.ADD_MEMBERS_ERROR')
    );
  } finally {
    isAdding.value = false;
  }
};

defineExpose({ open });
</script>

<template>
  <Dialog
    ref="dialogRef"
    :title="t('CONVERSATION.WHATSAPP_GROUP.ADD_MEMBERS_TITLE')"
    :description="
      hasResult ? '' : t('CONVERSATION.WHATSAPP_GROUP.ADD_MEMBERS_DESCRIPTION')
    "
    :confirm-button-label="
      hasResult
        ? t('CONVERSATION.WHATSAPP_GROUP.DONE')
        : t('CONVERSATION.WHATSAPP_GROUP.ADD_MEMBERS')
    "
    :show-cancel-button="!hasResult"
    :is-loading="isAdding"
    :disable-confirm-button="isAdding || (!hasResult && !members.length)"
    @confirm="addMembers"
  >
    <GroupInviteList
      v-if="hasResult"
      :conversation-id="conversationId"
      :phone-numbers="notAdded"
    />
    <div
      v-else
      class="px-3 py-2 border rounded-lg border-n-weak bg-n-alpha-black2 min-h-10"
    >
      <GroupMembersInput v-model="members" />
    </div>
  </Dialog>
</template>
