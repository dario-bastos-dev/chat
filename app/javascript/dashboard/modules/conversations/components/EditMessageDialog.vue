<script setup>
import { computed, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useStore } from 'vuex';
import { useAlert } from 'dashboard/composables';

import Dialog from 'dashboard/components-next/dialog/Dialog.vue';
import TextArea from 'dashboard/components-next/textarea/TextArea.vue';

const props = defineProps({
  conversationId: { type: Number, required: true },
  messageId: { type: Number, required: true },
  content: { type: String, required: true },
});

const { t } = useI18n();
const store = useStore();
const dialogRef = ref(null);
const isLoading = ref(false);
const editedContent = ref('');

const isUnchanged = computed(
  () => editedContent.value.trim() === props.content.trim()
);
const isFormInvalid = computed(
  () => !editedContent.value.trim() || isUnchanged.value
);

const open = () => {
  editedContent.value = props.content;
  dialogRef.value?.open();
};

const close = () => {
  dialogRef.value?.close();
};

const handleConfirm = async () => {
  if (isFormInvalid.value) return;

  isLoading.value = true;
  try {
    await store.dispatch('editMessage', {
      conversationId: props.conversationId,
      messageId: props.messageId,
      content: editedContent.value.trim(),
    });
    useAlert(t('CONVERSATION.CONTEXT_MENU.EDIT_MESSAGE.SUCCESS'));
    close();
  } catch (error) {
    // The API explains why WhatsApp refused (edit window closed, inbox offline).
    useAlert(
      error?.response?.data?.error ||
        t('CONVERSATION.CONTEXT_MENU.EDIT_MESSAGE.ERROR')
    );
  } finally {
    isLoading.value = false;
  }
};

defineExpose({ open, close });
</script>

<template>
  <Dialog
    ref="dialogRef"
    :title="t('CONVERSATION.CONTEXT_MENU.EDIT_MESSAGE.TITLE')"
    :description="t('CONVERSATION.CONTEXT_MENU.EDIT_MESSAGE.DESCRIPTION')"
    :confirm-button-label="t('CONVERSATION.CONTEXT_MENU.EDIT_MESSAGE.SUBMIT')"
    :is-loading="isLoading"
    :disable-confirm-button="isFormInvalid"
    @confirm="handleConfirm"
  >
    <TextArea v-model="editedContent" class="w-full" auto-height />
  </Dialog>
</template>
