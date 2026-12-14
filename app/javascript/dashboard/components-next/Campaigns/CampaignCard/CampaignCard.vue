<script setup>
import { ref, computed } from 'vue';
import { useI18n } from 'vue-i18n';
import { useMessageFormatter } from 'shared/composables/useMessageFormatter';
import { getInboxIconByType, INBOX_TYPES } from 'dashboard/helper/inbox';
import { useStore } from 'dashboard/composables/store';
import { useAlert } from 'dashboard/composables';

import CardLayout from 'dashboard/components-next/CardLayout.vue';
import Button from 'dashboard/components-next/button/Button.vue';
import LiveChatCampaignDetails from './LiveChatCampaignDetails.vue';
import SMSCampaignDetails from './SMSCampaignDetails.vue';

const props = defineProps({
  campaignId: {
    type: Number,
    default: 0,
  },
  title: {
    type: String,
    default: '',
  },
  message: {
    type: String,
    default: '',
  },
  isLiveChatType: {
    type: Boolean,
    default: false,
  },
  isEnabled: {
    type: Boolean,
    default: false,
  },
  status: {
    type: String,
    default: '',
  },
  sender: {
    type: Object,
    default: null,
  },
  inbox: {
    type: Object,
    default: null,
  },
  scheduledAt: {
    type: Number,
    default: 0,
  },
  conversationsCount: {
    type: Number,
    default: 0,
  },
  totalContacts: {
    type: Number,
    default: 0,
  },
  showEdit: {
    type: Boolean,
    default: false,
  },
  showAnalytics: {
    type: Boolean,
    default: false,
  },
});

const emit = defineEmits(['edit', 'delete', 'analytics']);

const { t } = useI18n();
const store = useStore();

const isLoading = ref(false);

const STATUS_ACTIVE = 'active';
const STATUS_COMPLETED = 'completed';
const STATUS_PAUSED = 'paused';
const STATUS_PROCESSING = 'processing';

const { formatMessage } = useMessageFormatter();

const isActive = computed(() =>
  props.isLiveChatType ? props.isEnabled : props.status !== STATUS_COMPLETED
);

// A processing campaign is already sending, so edits cannot apply to the run.
const isEditable = computed(
  () =>
    props.isLiveChatType ||
    (props.showEdit &&
      props.status !== STATUS_COMPLETED &&
      props.status !== STATUS_PROCESSING)
);
const statusTextColor = computed(() => {
  if (props.status === STATUS_PAUSED) return 'text-n-amber-11';
  return {
    'text-n-teal-11': isActive.value,
    'text-n-slate-12': !isActive.value,
  };
});

const campaignStatus = computed(() => {
  if (props.isLiveChatType) {
    return props.isEnabled
      ? t('CAMPAIGN.LIVE_CHAT.CARD.STATUS.ENABLED')
      : t('CAMPAIGN.LIVE_CHAT.CARD.STATUS.DISABLED');
  }

  if (props.status === STATUS_PAUSED) {
    return t('CAMPAIGN.STATUS.PAUSED');
  }

  if (props.status === STATUS_COMPLETED) {
    return t('CAMPAIGN.SMS.CARD.STATUS.COMPLETED');
  }

  if (props.status === STATUS_PROCESSING) {
    return t('CAMPAIGN.SMS.CARD.STATUS.PROCESSING');
  }

  const isScheduledInFuture = props.scheduledAt * 1000 > Date.now();
  return isScheduledInFuture
    ? t('CAMPAIGN.SMS.CARD.STATUS.SCHEDULED')
    : t('CAMPAIGN.SMS.CARD.STATUS.IN_PROGRESS');
});

const inboxName = computed(() => props.inbox?.name || '');

const inboxIcon = computed(() => {
  const {
    medium,
    channel_type: type,
    voice_enabled: voiceEnabled,
    provider,
  } = props.inbox;
  return getInboxIconByType(type, medium, 'fill', voiceEnabled, provider);
});

// WhatsApp and API campaigns reread their status before each message, so the server holds the next one.
// An SMS campaign sends in one pass and cannot be paused or stopped while it sends.
const STEPPED_CHANNEL_TYPES = [INBOX_TYPES.WHATSAPP, INBOX_TYPES.API];
const canPause = computed(
  () =>
    props.status === STATUS_PROCESSING &&
    STEPPED_CHANNEL_TYPES.includes(props.inbox?.channel_type)
);
const canResume = computed(() => props.status === STATUS_PAUSED);
const canStop = computed(() => canPause.value || canResume.value);

const changeStatus = async (newStatus, successMessage, errorMessage) => {
  if (isLoading.value) return;
  isLoading.value = true;
  try {
    await store.dispatch('campaigns/update', {
      id: props.campaignId,
      campaign_status: newStatus,
    });
    useAlert(successMessage);
  } catch {
    useAlert(errorMessage);
  } finally {
    isLoading.value = false;
  }
};

const handlePause = () =>
  changeStatus(
    STATUS_PAUSED,
    t('CAMPAIGN.STATUS.PAUSE_SUCCESS'),
    t('CAMPAIGN.STATUS.PAUSE_ERROR')
  );

const handleResume = () =>
  changeStatus(
    STATUS_ACTIVE,
    t('CAMPAIGN.STATUS.RESUMED'),
    t('CAMPAIGN.STATUS.RESUME_ERROR')
  );

const handleStop = () =>
  changeStatus(
    STATUS_COMPLETED,
    t('CAMPAIGN.STATUS.STOPPED'),
    t('CAMPAIGN.STATUS.STOP_ERROR')
  );
</script>

<template>
  <CardLayout layout="row">
    <div class="flex flex-col items-start justify-between flex-1 min-w-0 gap-2">
      <div class="flex justify-between gap-3 w-fit">
        <span
          class="text-base font-medium capitalize text-n-slate-12 line-clamp-1"
        >
          {{ title }}
        </span>
        <span
          class="text-xs font-medium inline-flex items-center h-6 px-2 py-0.5 rounded-md bg-n-alpha-2"
          :class="statusTextColor"
        >
          {{ campaignStatus }}
        </span>
      </div>
      <div
        v-dompurify-html="formatMessage(message, false, false, false)"
        class="text-sm text-n-slate-11 line-clamp-1 [&>p]:mb-0 h-6"
      />
      <div class="flex items-center w-full h-6 gap-2 overflow-hidden">
        <LiveChatCampaignDetails
          v-if="isLiveChatType"
          :sender="sender"
          :inbox-name="inboxName"
          :inbox-icon="inboxIcon"
        />
        <SMSCampaignDetails
          v-else
          :inbox-name="inboxName"
          :inbox-icon="inboxIcon"
          :scheduled-at="scheduledAt"
          :conversations-count="conversationsCount"
          :total-contacts="totalContacts"
        />
      </div>
    </div>
    <div class="flex items-center justify-end gap-2">
      <Button
        v-if="canPause"
        v-tooltip.top="t('CAMPAIGN.STATUS.ACTIONS.PAUSE')"
        variant="faded"
        size="sm"
        color="amber"
        icon="i-lucide-pause"
        :title="t('CAMPAIGN.STATUS.ACTIONS.PAUSE')"
        :disabled="isLoading"
        :is-loading="isLoading"
        @click="handlePause"
      />
      <Button
        v-if="canResume"
        v-tooltip.top="t('CAMPAIGN.STATUS.ACTIONS.RESUME')"
        variant="faded"
        size="sm"
        color="teal"
        icon="i-lucide-play"
        :title="t('CAMPAIGN.STATUS.ACTIONS.RESUME')"
        :disabled="isLoading"
        :is-loading="isLoading"
        @click="handleResume"
      />
      <Button
        v-if="canStop"
        v-tooltip.top="t('CAMPAIGN.STATUS.ACTIONS.STOP')"
        variant="faded"
        size="sm"
        color="ruby"
        icon="i-lucide-square"
        :title="t('CAMPAIGN.STATUS.ACTIONS.STOP')"
        :disabled="isLoading"
        :is-loading="isLoading"
        @click="handleStop"
      />
      <Button
        v-if="showAnalytics"
        v-tooltip.top="t('CAMPAIGN.WHATSAPP.CARD.ANALYTICS')"
        variant="faded"
        size="sm"
        color="slate"
        icon="i-lucide-chart-no-axes-column"
        :title="t('CAMPAIGN.WHATSAPP.CARD.ANALYTICS')"
        @click="emit('analytics')"
      />
      <Button
        v-if="isEditable"
        variant="faded"
        size="sm"
        color="slate"
        icon="i-lucide-sliders-vertical"
        @click="emit('edit')"
      />
      <Button
        variant="faded"
        color="ruby"
        size="sm"
        icon="i-lucide-trash"
        @click="emit('delete')"
      />
    </div>
  </CardLayout>
</template>
