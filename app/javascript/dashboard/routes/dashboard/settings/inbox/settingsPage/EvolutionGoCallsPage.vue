<script setup>
import { ref, watch } from 'vue';
import { useStore } from 'vuex';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import InboxesAPI from 'dashboard/api/inboxes';
import SettingsToggleSection from 'dashboard/components-next/Settings/SettingsToggleSection.vue';
import CallRecordingSettings from './CallRecordingSettings.vue';

const props = defineProps({
  inbox: {
    type: Object,
    required: true,
  },
});

const store = useStore();
const { t } = useI18n();

const inboundCallsEnabled = ref(props.inbox.inbound_calls_enabled !== false);
const isSaving = ref(false);

watch(
  () => props.inbox.inbound_calls_enabled,
  value => {
    inboundCallsEnabled.value = value !== false;
  }
);

// Applied optimistically and rolled back if the save fails, as the recording
// switches below do.
const toggleInboundCalls = async value => {
  if (isSaving.value) return;
  const previous = inboundCallsEnabled.value;
  inboundCallsEnabled.value = value;
  isSaving.value = true;
  try {
    await InboxesAPI.setInboundCalls(props.inbox.id, value);
    await store.dispatch('inboxes/get', props.inbox.id);
    useAlert(t('INBOX_MGMT.EDIT.API.SUCCESS_MESSAGE'));
  } catch (_) {
    inboundCallsEnabled.value = previous;
    useAlert(t('INBOX_MGMT.EDIT.API.ERROR_MESSAGE'));
  } finally {
    isSaving.value = false;
  }
};
</script>

<template>
  <div class="flex flex-col gap-6">
    <SettingsToggleSection
      :class="{ 'pointer-events-none opacity-60': isSaving }"
      :header="t('INBOX_MGMT.EVOLUTION_GO_CALLS.INBOUND.LABEL')"
      :description="t('INBOX_MGMT.EVOLUTION_GO_CALLS.INBOUND.DESCRIPTION')"
      :model-value="inboundCallsEnabled"
      @update:model-value="toggleInboundCalls"
    />
    <CallRecordingSettings :inbox="inbox" />
  </div>
</template>
