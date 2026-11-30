<script setup>
import { reactive, computed, watch, ref } from 'vue';
import { useI18n } from 'vue-i18n';
import { useVuelidate } from '@vuelidate/core';
import { required, minLength, requiredIf } from '@vuelidate/validators';
import { useMapGetter } from 'dashboard/composables/store';
import { useAdmin } from 'dashboard/composables/useAdmin';
import CampaignsAPI from 'dashboard/api/campaigns';

import Input from 'dashboard/components-next/input/Input.vue';
import Button from 'dashboard/components-next/button/Button.vue';
import ComboBox from 'dashboard/components-next/combobox/ComboBox.vue';
import TagMultiSelectComboBox from 'dashboard/components-next/combobox/TagMultiSelectComboBox.vue';
import CampaignStageSelect from 'dashboard/components-next/Campaigns/CampaignStageSelect.vue';
import TextArea from 'dashboard/components-next/textarea/TextArea.vue';
import Switch from 'dashboard/components-next/switch/Switch.vue';

const emit = defineEmits(['submit', 'cancel']);

const LEAD_SCOPES = { OWN: 'own', ALL: 'all' };

const { t } = useI18n();
const { isAdmin } = useAdmin();
const currentUserId = useMapGetter('getCurrentUserID');

const formState = {
  uiFlags: useMapGetter('campaigns/getUIFlags'),
  labels: useMapGetter('labels/getLabels'),
  inboxes: useMapGetter('inboxes/getWhatsAppLiteInboxes'),
};

const getInitialState = () => ({
  title: '',
  inboxId: null,
  message: '',
  scheduledAt: null,
  selectedAudience: [],
  selectedStages: [],
  targetType: 'contacts',
  // Agents start on their own leads, so a campaign only reaches everyone on purpose.
  leadScope: isAdmin.value ? LEAD_SCOPES.ALL : LEAD_SCOPES.OWN,
  isScheduled: false,
  file: null,
  attachmentFileType: 'file',
  cadenceInterval: 2,
  pauseAfter: null,
});

const state = reactive(getInitialState());

const onlyOwnLeads = computed(() => state.leadScope === LEAD_SCOPES.OWN);

const leadScopeOptions = computed(() => [
  {
    value: LEAD_SCOPES.OWN,
    label: t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.LEAD_SCOPE.OWN'),
  },
  {
    value: LEAD_SCOPES.ALL,
    label: t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.LEAD_SCOPE.ALL'),
  },
]);

const audienceEstimate = ref(0);
const isLoadingEstimate = ref(false);

const rules = {
  title: { required, minLength: minLength(1) },
  inboxId: { required },
  message: {
    required: requiredIf(() => !state.file),
  },
  scheduledAt: {
    required: requiredIf(() => state.isScheduled),
  },
  // Labels and CRM stages narrow each other down, and either one alone is a valid audience.
  selectedAudience: {
    required: requiredIf(() => !state.selectedStages.length),
  },
};

const v$ = useVuelidate(rules, state);

const isCreating = computed(() => formState.uiFlags.value.isCreating);

const currentDateTime = computed(() => {
  // Added to disable the scheduled at field from being set to the current time
  const now = new Date();
  const localTime = new Date(now.getTime() - now.getTimezoneOffset() * 60000);
  return localTime.toISOString().slice(0, 16);
});

const mapToOptions = (items, valueKey, labelKey) =>
  items?.map(item => ({
    value: item[valueKey],
    label: item[labelKey],
  })) ?? [];

const audienceList = computed(() =>
  mapToOptions(formState.labels.value, 'id', 'title')
);

const inboxOptions = computed(() =>
  mapToOptions(formState.inboxes.value, 'id', 'name')
);

const getErrorMessage = (field, errorKey) => {
  const baseKey = 'CAMPAIGN.WHATSAPP_LITE.CREATE.FORM';
  return v$.value[field].$error ? t(`${baseKey}.${errorKey}.ERROR`) : '';
};

const formErrors = computed(() => ({
  title: getErrorMessage('title', 'TITLE'),
  inbox: getErrorMessage('inboxId', 'INBOX'),
  message: getErrorMessage('message', 'MESSAGE'),
  scheduledAt: getErrorMessage('scheduledAt', 'SCHEDULED_AT'),
  audience: getErrorMessage('selectedAudience', 'AUDIENCE'),
}));

const isSubmitDisabled = computed(() => v$.value.$invalid);

const formatToUTCString = localDateTime =>
  localDateTime ? new Date(localDateTime).toISOString() : null;

const resetState = () => {
  Object.assign(state, getInitialState());
  v$.value.$reset();
};

const handleCancel = () => emit('cancel');

const handleFileUpload = event => {
  const file = event.target.files[0];
  if (file) {
    state.file = file;
    if (file.type.startsWith('image/')) {
      state.attachmentFileType = 'image';
    } else if (file.type.startsWith('audio/')) {
      state.attachmentFileType = 'audio';
    } else if (file.type.startsWith('video/')) {
      state.attachmentFileType = 'video';
    } else {
      state.attachmentFileType = 'file';
    }
  }
};

let estimateTimeout = null;
watch(
  () => [
    state.selectedAudience,
    state.selectedStages,
    state.inboxId,
    state.targetType,
    state.leadScope,
  ],
  () => {
    if (estimateTimeout) clearTimeout(estimateTimeout);
    if (
      !state.inboxId ||
      (!state.selectedAudience.length && !state.selectedStages.length)
    ) {
      audienceEstimate.value = 0;
      return;
    }
    isLoadingEstimate.value = true;
    estimateTimeout = setTimeout(async () => {
      try {
        const response = await CampaignsAPI.getAudienceEstimate({
          inboxId: state.inboxId,
          targetType: state.targetType,
          labelIds: state.selectedAudience,
          stageIds: state.selectedStages,
          assigneeId: onlyOwnLeads.value ? currentUserId.value : null,
        });
        audienceEstimate.value = response.data.count;
      } catch {
        audienceEstimate.value = 0;
      } finally {
        isLoadingEstimate.value = false;
      }
    }, 500);
  },
  { deep: true }
);

// The server fills in the agent of the Assignee entry.
const audienceEntries = () => [
  { type: 'Target', value: state.targetType },
  ...state.selectedAudience.map(id => ({ id, type: 'Label' })),
  ...state.selectedStages.map(id => ({ id, type: 'Stage' })),
  ...(onlyOwnLeads.value ? [{ type: 'Assignee' }] : []),
];

const prepareCampaignDetails = () => {
  if (state.file) {
    const formData = new FormData();
    formData.append('campaign[title]', state.title);
    formData.append('campaign[message]', state.message);
    formData.append('campaign[inbox_id]', state.inboxId);
    formData.append('campaign[cadence_interval]', state.cadenceInterval);
    formData.append(
      'campaign[trigger_rules][attachment_file_type]',
      state.attachmentFileType
    );

    if (state.pauseAfter !== null && state.pauseAfter !== '') {
      formData.append('campaign[pause_after]', state.pauseAfter);
    }

    if (state.isScheduled && state.scheduledAt) {
      formData.append(
        'campaign[scheduled_at]',
        formatToUTCString(state.scheduledAt)
      );
    }

    audienceEntries().forEach((entry, index) => {
      Object.entries(entry).forEach(([key, value]) => {
        formData.append(`campaign[audience][${index}][${key}]`, value);
      });
    });

    formData.append('campaign[attachments][]', state.file);
    return formData;
  }

  return {
    title: state.title,
    message: state.message,
    inbox_id: state.inboxId,
    cadence_interval: state.cadenceInterval,
    pause_after:
      state.pauseAfter !== null && state.pauseAfter !== ''
        ? state.pauseAfter
        : null,
    scheduled_at: state.isScheduled
      ? formatToUTCString(state.scheduledAt)
      : null,
    audience: audienceEntries(),
  };
};

const handleSubmit = async () => {
  const isFormValid = await v$.value.$validate();
  if (!isFormValid) return;

  emit('submit', prepareCampaignDetails());
  resetState();
  handleCancel();
};
</script>

<template>
  <form class="flex flex-col gap-4" @submit.prevent="handleSubmit">
    <Input
      v-model="state.title"
      :label="t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.TITLE.LABEL')"
      :placeholder="t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.TITLE.PLACEHOLDER')"
      :message="formErrors.title"
      :message-type="formErrors.title ? 'error' : 'info'"
    />

    <div class="flex flex-col gap-1">
      <label for="inbox" class="mb-0.5 text-sm font-medium text-n-slate-12">
        {{ t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.INBOX.LABEL') }}
      </label>
      <ComboBox
        id="inbox"
        v-model="state.inboxId"
        :options="inboxOptions"
        :has-error="!!formErrors.inbox"
        :placeholder="t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.INBOX.PLACEHOLDER')"
        :message="formErrors.inbox"
        class="[&>div>button]:bg-n-alpha-black2 [&>div>button:not(.focused)]:dark:outline-n-weak [&>div>button:not(.focused)]:hover:!outline-n-slate-6"
      />
    </div>

    <TextArea
      v-model="state.message"
      :label="t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.MESSAGE.LABEL')"
      :placeholder="t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.MESSAGE.PLACEHOLDER')"
      :message="formErrors.message"
      :message-type="formErrors.message ? 'error' : 'info'"
      class="min-h-[100px]"
    />

    <div class="flex flex-col gap-1">
      <label for="audience" class="mb-0.5 text-sm font-medium text-n-slate-12">
        {{ t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.AUDIENCE.LABEL') }}
      </label>
      <TagMultiSelectComboBox
        v-model="state.selectedAudience"
        :options="audienceList"
        :label="t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.AUDIENCE.LABEL')"
        :placeholder="
          t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.AUDIENCE.PLACEHOLDER')
        "
        :has-error="!!formErrors.audience"
        :message="formErrors.audience"
        class="[&>div>button]:bg-n-alpha-black2"
      />
    </div>

    <div class="flex flex-col gap-1">
      <label
        for="audience-stages"
        class="mb-0.5 text-sm font-medium text-n-slate-12"
      >
        {{ t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.STAGES.LABEL') }}
      </label>
      <CampaignStageSelect
        id="audience-stages"
        v-model="state.selectedStages"
        :placeholder="
          t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.STAGES.PLACEHOLDER')
        "
        class="[&>div>button]:bg-n-alpha-black2"
      />
      <p class="text-xs text-n-slate-10 mt-1">
        {{ t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.STAGES.HINT') }}
      </p>
    </div>

    <div class="flex flex-col gap-2">
      <span class="text-sm font-medium text-n-slate-12">
        {{ t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.LEAD_SCOPE.LABEL') }}
      </span>
      <div class="flex gap-4">
        <label
          v-for="option in leadScopeOptions"
          :key="option.value"
          class="flex items-center gap-2 cursor-pointer"
        >
          <input
            v-model="state.leadScope"
            type="radio"
            name="leadScopeLite"
            :value="option.value"
            class="size-4 accent-n-blue-9"
          />
          <span class="text-sm text-n-slate-12">{{ option.label }}</span>
        </label>
      </div>
      <p class="text-xs text-n-slate-10">
        {{ t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.LEAD_SCOPE.HINT') }}
      </p>
    </div>

    <div
      v-if="audienceEstimate > 0"
      class="flex items-center gap-2 px-3 py-2 rounded-lg bg-n-alpha-2"
    >
      <span class="i-lucide-users text-n-slate-11 size-4" />
      <span class="text-sm text-n-slate-11">
        {{
          t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.AUDIENCE_ESTIMATE', {
            count: audienceEstimate,
          })
        }}
      </span>
    </div>

    <div class="flex flex-col gap-2 mt-2 mb-2">
      <label class="text-sm font-medium text-n-slate-12">
        {{ t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.TARGET_TYPE.LABEL') }}
      </label>
      <div class="flex gap-4">
        <label class="flex items-center gap-2 cursor-pointer">
          <input
            v-model="state.targetType"
            type="radio"
            name="targetLiteType"
            value="contacts"
            class="size-4 accent-n-blue-9"
          />
          <span class="text-sm text-n-slate-12">
            {{ t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.TARGET_TYPE.CONTACTS') }}
          </span>
        </label>
        <label class="flex items-center gap-2 cursor-pointer">
          <input
            v-model="state.targetType"
            type="radio"
            name="targetLiteType"
            value="conversations"
            class="size-4 accent-n-blue-9"
          />
          <span class="text-sm text-n-slate-12">
            {{
              t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.TARGET_TYPE.CONVERSATIONS')
            }}
          </span>
        </label>
      </div>
    </div>

    <Input
      v-model.number="state.cadenceInterval"
      :label="t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.CADENCE_INTERVAL.LABEL')"
      :placeholder="
        t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.CADENCE_INTERVAL.PLACEHOLDER')
      "
      type="number"
      min="1"
    />

    <Input
      v-model.number="state.pauseAfter"
      :label="t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.PAUSE_AFTER.LABEL')"
      :placeholder="
        t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.PAUSE_AFTER.PLACEHOLDER')
      "
      type="number"
      min="1"
    />
    <p class="text-xs text-n-slate-10 -mt-2">
      {{ t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.PAUSE_AFTER.HINT') }}
    </p>

    <div class="flex flex-col gap-1">
      <label class="mb-0.5 text-sm font-medium text-n-slate-12">
        {{ t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.ATTACHMENT.LABEL') }}
      </label>
      <input
        type="file"
        accept="image/*,audio/*,video/*,application/pdf,application/msword,application/vnd.openxmlformats-officedocument.wordprocessingml.document"
        class="block w-full text-sm text-n-slate-11 file:mr-4 file:py-2 file:px-4 file:rounded-md file:border-0 file:text-sm file:font-semibold file:bg-n-alpha-2 file:text-n-slate-12 hover:file:bg-n-alpha-3"
        @change="handleFileUpload"
      />
      <p class="text-xs text-n-slate-10 mt-1">
        {{ t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.ATTACHMENT.HINT') }}
      </p>
    </div>

    <div v-if="state.file" class="flex flex-col gap-1">
      <label class="mb-0.5 text-sm font-medium text-n-slate-12">
        {{ t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.ATTACHMENT.TYPE_LABEL') }}
      </label>
      <select
        v-model="state.attachmentFileType"
        class="block w-full text-sm rounded-md border-n-slate-3 bg-n-alpha-2 text-n-slate-12 p-2.5 focus:border-n-teal-11 focus:ring-n-teal-11 focus:outline-none"
      >
        <option value="image">
          {{ t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.ATTACHMENT.TYPES.IMAGE') }}
        </option>
        <option value="video">
          {{ t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.ATTACHMENT.TYPES.VIDEO') }}
        </option>
        <option value="audio">
          {{ t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.ATTACHMENT.TYPES.AUDIO') }}
        </option>
        <option value="file">
          {{ t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.ATTACHMENT.TYPES.FILE') }}
        </option>
      </select>
      <p class="text-xs text-n-slate-10 mt-1">
        {{ t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.ATTACHMENT.TYPE_HINT') }}
      </p>
    </div>

    <div class="flex items-center gap-3">
      <Switch v-model="state.isScheduled" />
      <label class="text-sm font-medium text-n-slate-12">
        {{ t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.SCHEDULE_CAMPAIGN') }}
      </label>
    </div>

    <Input
      v-if="state.isScheduled"
      v-model="state.scheduledAt"
      :label="t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.SCHEDULED_AT.LABEL')"
      type="datetime-local"
      :min="currentDateTime"
      :placeholder="
        t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.SCHEDULED_AT.PLACEHOLDER')
      "
      :message="formErrors.scheduledAt"
      :message-type="formErrors.scheduledAt ? 'error' : 'info'"
    />

    <div class="flex gap-3 justify-between items-center w-full">
      <Button
        variant="faded"
        color="slate"
        type="button"
        :label="t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.BUTTONS.CANCEL')"
        class="w-full bg-n-alpha-2 text-n-blue-text hover:bg-n-alpha-3"
        @click="handleCancel"
      />
      <Button
        :label="t('CAMPAIGN.WHATSAPP_LITE.CREATE.FORM.BUTTONS.CREATE')"
        class="w-full"
        type="submit"
        :is-loading="isCreating"
        :disabled="isCreating || isSubmitDisabled"
      />
    </div>
  </form>
</template>
