<script setup>
import { computed, onActivated, onMounted, reactive, ref, watch } from 'vue';
import { useI18n } from 'vue-i18n';
import { useRoute, useRouter } from 'vue-router';

import { isWhatsAppComplete } from '@chatwoot/utils';
import {
  CAMPAIGN_LEAD_SCOPES,
  CAMPAIGN_TYPES,
} from 'shared/constants/campaign';
import { CAMPAIGNS_EVENTS } from 'dashboard/helper/AnalyticsHelper/events';
import { useAlert, useTrack } from 'dashboard/composables';
import { useMapGetter, useStore } from 'dashboard/composables/store';
import { useAdmin } from 'dashboard/composables/useAdmin';
import {
  COMPONENT_TYPES,
  buildTemplateParameters,
  normalizeTemplateParameters,
  DEFAULT_CATEGORY,
  DEFAULT_LANGUAGE,
  findComponentByType,
  getTemplateKey,
  isValidTemplateMediaUrl,
  renderTemplatePreview,
} from 'dashboard/helper/templateHelper';
import { useAbortableRequest } from 'dashboard/composables/useAbortableRequest';
import InboxHealthAPI from 'dashboard/api/inboxHealth';
import CampaignsAPI from 'dashboard/api/campaigns';

import Breadcrumb from 'dashboard/components-next/breadcrumb/Breadcrumb.vue';
import Button from 'dashboard/components-next/button/Button.vue';
import Input from 'dashboard/components-next/input/Input.vue';
import CampaignLeadScope from 'dashboard/components-next/Campaigns/CampaignLeadScope.vue';
import SectionCard from 'dashboard/components-next/Campaigns/WhatsAppCampaign/SectionCard.vue';
import BasicSettingsFields from 'dashboard/components-next/Campaigns/WhatsAppCampaign/BasicSettingsFields.vue';
import AudienceFields from 'dashboard/components-next/Campaigns/WhatsAppCampaign/AudienceFields.vue';
import TemplateFields from 'dashboard/components-next/Campaigns/WhatsAppCampaign/TemplateFields.vue';
import AccountInformationCard from 'dashboard/components-next/Campaigns/WhatsAppCampaign/AccountInformationCard.vue';
import MessagePreviewCard from 'dashboard/components-next/Campaigns/WhatsAppCampaign/MessagePreviewCard.vue';
import SchedulePopover from 'dashboard/components-next/Campaigns/WhatsAppCampaign/SchedulePopover.vue';

const SECTION_FIELDS = {
  basic: ['title', 'inboxId'],
  audience: ['audienceIds', 'stageIds', 'targetType', 'leadScope'],
  delivery: ['cadenceInterval', 'pauseAfter'],
  template: ['templateId', 'processedParams'],
};

const { t, te, locale } = useI18n();
const route = useRoute();
const router = useRouter();
const store = useStore();
const { isAdmin } = useAdmin();

const campaigns = useMapGetter('campaigns/getWhatsAppCampaigns');
const labels = useMapGetter('labels/getLabels');
const whatsAppInboxes = useMapGetter('inboxes/getWhatsAppInboxes');
const whatsAppTemplates = useMapGetter('inboxes/getFilteredWhatsAppTemplates');
const uiFlags = useMapGetter('campaigns/getUIFlags');
const currentUserId = useMapGetter('getCurrentUserID');
const getAgentById = useMapGetter('agents/getAgentById');

const buildState = () => ({
  title: '',
  inboxId: null,
  templateId: null,
  processedParams: {},
  audienceIds: [],
  stageIds: [],
  targetType: 'contacts',
  // Agents start on their own leads, so a campaign only reaches everyone on purpose.
  leadScope: isAdmin.value
    ? CAMPAIGN_LEAD_SCOPES.ALL
    : CAMPAIGN_LEAD_SCOPES.OWN,
  cadenceInterval: 2,
  pauseAfter: null,
  scheduledAt: '',
});

const snapshot = value => JSON.parse(JSON.stringify(value));

const state = reactive(buildState());
const savedState = ref(buildState());
const hydratedId = ref(null);
const healthData = ref(null);

const campaignId = computed(() => route.params.campaignId);
const isEditMode = computed(() => Boolean(campaignId.value));

const campaign = computed(() =>
  campaigns.value.find(record => String(record.id) === String(campaignId.value))
);

// The reached recipients are recorded as contacts or as conversations, so the server keeps the target
// once the campaign has reached someone.
const isTargetLocked = computed(
  () => isEditMode.value && (campaign.value?.conversations_count ?? 0) > 0
);

const findLeadOwner = record =>
  record?.audience?.find(item => item.type === 'Assignee');

const onlyOwnLeads = computed(
  () => state.leadScope === CAMPAIGN_LEAD_SCOPES.OWN
);

// Mirrors the server: a saved campaign keeps its agent, otherwise whoever limits it becomes the owner.
const leadOwnerId = computed(
  () => findLeadOwner(campaign.value)?.id ?? currentUserId.value
);

const leadOwnerName = computed(() => {
  if (leadOwnerId.value === currentUserId.value) return '';

  return (
    getAgentById.value(leadOwnerId.value).name ||
    t('CAMPAIGN.LEAD_SCOPE.OTHER_AGENT')
  );
});

const templatesFor = inboxId => whatsAppTemplates.value(inboxId);

const templates = computed(() => templatesFor(state.inboxId));

const selectedTemplate = computed(
  () =>
    templates.value.find(item => getTemplateKey(item) === state.templateId) ??
    null
);

const toDateTimeInput = seconds => {
  const date = new Date(seconds * 1000);
  return new Date(date.getTime() - date.getTimezoneOffset() * 60000)
    .toISOString()
    .slice(0, 16);
};

const applyCampaign = record => {
  const {
    name,
    language,
    processed_params: params,
  } = record.template_params ?? {};
  const template = templatesFor(record.inbox.id).find(
    item => item.name === name && item.language === language
  );

  Object.assign(state, {
    title: record.title,
    inboxId: record.inbox.id,
    templateId: template ? getTemplateKey(template) : null,
    processedParams: snapshot({
      ...(template ? buildTemplateParameters(template) : {}),
      ...normalizeTemplateParameters(params ?? {}),
    }),
    audienceIds: (record.audience ?? [])
      .filter(item => item.type === 'Label')
      .map(item => item.id),
    stageIds: (record.audience ?? [])
      .filter(item => item.type === 'Stage')
      .map(item => item.id),
    targetType:
      (record.audience ?? []).find(item => item.type === 'Target')?.value ??
      'contacts',
    leadScope: findLeadOwner(record)
      ? CAMPAIGN_LEAD_SCOPES.OWN
      : CAMPAIGN_LEAD_SCOPES.ALL,
    cadenceInterval: record.cadence_interval ?? 2,
    pauseAfter: record.pause_after ?? null,
    scheduledAt: toDateTimeInput(record.scheduled_at),
  });
  savedState.value = snapshot(state);
};

const resetForm = () => {
  Object.assign(state, buildState());
  savedState.value = buildState();
  hydratedId.value = null;
};

// Campaign and inbox records land at different times, so hydrate once both are
// available and never again for the same campaign, to avoid clobbering edits.
watch(
  [
    () => route.name,
    campaignId,
    campaign,
    () => whatsAppInboxes.value.length,
    () => uiFlags.value.hasFetched,
    () => uiFlags.value.isFetching,
  ],
  () => {
    if (
      !['campaigns_whatsapp_new', 'campaigns_whatsapp_edit'].includes(
        route.name
      )
    )
      return;
    const record = campaign.value;
    if (!record) {
      if (hydratedId.value !== null) resetForm();
      if (
        isEditMode.value &&
        uiFlags.value.hasFetched &&
        !uiFlags.value.isFetching
      ) {
        router.replace({ name: 'campaigns_whatsapp_index' });
      }
      return;
    }
    if (['processing', 'completed'].includes(record.campaign_status)) {
      router.replace({ name: 'campaigns_whatsapp_index' });
      return;
    }
    if (!whatsAppInboxes.value.length || hydratedId.value === record.id) return;
    hydratedId.value = record.id;
    applyCampaign(record);
  },
  { immediate: true }
);

const { run: runHealthRequest, abort: abortHealthRequest } =
  useAbortableRequest();

watch(
  () => state.inboxId,
  async inboxId => {
    if (!isEditMode.value) {
      state.templateId = null;
      state.processedParams = {};
    }
    abortHealthRequest();
    healthData.value = null;
    if (!inboxId) return;
    try {
      await runHealthRequest(async signal => {
        const { data } = await InboxHealthAPI.getHealthStatus(inboxId, {
          signal,
        });
        if (!signal.aborted) healthData.value = data;
      });
    } catch {
      healthData.value = null;
    }
  },
  { immediate: true }
);

const messagingTier = computed(() => {
  const tier = healthData.value?.messaging_limit_tier;
  const key = `INBOX_MGMT.ACCOUNT_HEALTH.VALUES.TIERS.${tier}`;
  return tier !== 'UNKNOWN' && te(key) ? t(key) : '';
});

const breadcrumbItems = computed(() => [
  {
    label: t('CAMPAIGN.WHATSAPP.HEADER_TITLE'),
    routeName: 'campaigns_whatsapp_index',
  },
  {
    label: isEditMode.value
      ? campaign.value?.title
      : t('CAMPAIGN.WHATSAPP.FORM.CREATE_TITLE'),
  },
]);

const isTemplateComplete = computed(
  () =>
    !!selectedTemplate.value &&
    isWhatsAppComplete(selectedTemplate.value, state.processedParams) &&
    (state.processedParams.buttons ?? []).every(
      button => !button || !!button.parameter
    ) &&
    isValidTemplateMediaUrl(state.processedParams.header?.media_url)
);

const isDeliveryValid = computed(
  () =>
    Number(state.cadenceInterval) >= 1 &&
    (!state.pauseAfter || Number(state.pauseAfter) > 0)
);

// Labels and CRM stages narrow each other down, and either one alone is a valid audience.
const hasAudience = computed(
  () => state.audienceIds.length > 0 || state.stageIds.length > 0
);

const isValid = computed(
  () =>
    !!state.title &&
    !!state.inboxId &&
    hasAudience.value &&
    isDeliveryValid.value &&
    isTemplateComplete.value
);

const isSectionDirty = section =>
  SECTION_FIELDS[section].some(
    field =>
      JSON.stringify(state[field]) !== JSON.stringify(savedState.value[field])
  );

const commitSection = (section, submitted) => {
  const saved = snapshot(savedState.value);
  SECTION_FIELDS[section].forEach(field => {
    saved[field] = submitted[field];
  });
  savedState.value = saved;
};

// The Target entry tells the sender whether to reach the matching contacts or their open conversations.
// The server fills in the agent of the Assignee entry.
const audiencePayload = computed(() => [
  { type: 'Target', value: state.targetType },
  ...state.audienceIds.map(id => ({ id, type: 'Label' })),
  ...state.stageIds.map(id => ({ id, type: 'Stage' })),
  ...(onlyOwnLeads.value ? [{ type: 'Assignee' }] : []),
]);

const deliveryPayload = computed(() => ({
  cadence_interval: Number(state.cadenceInterval),
  pause_after: state.pauseAfter ? Number(state.pauseAfter) : null,
}));

const estimateAssigneeId = computed(() =>
  onlyOwnLeads.value ? leadOwnerId.value : null
);

const audienceEstimate = ref(0);
let estimateTimeout = null;
watch(
  () => [
    state.audienceIds,
    state.stageIds,
    state.inboxId,
    state.targetType,
    estimateAssigneeId.value,
  ],
  () => {
    clearTimeout(estimateTimeout);
    if (!state.inboxId || !hasAudience.value) {
      audienceEstimate.value = 0;
      return;
    }
    estimateTimeout = setTimeout(async () => {
      try {
        const { data } = await CampaignsAPI.getAudienceEstimate({
          inboxId: state.inboxId,
          targetType: state.targetType,
          labelIds: state.audienceIds,
          stageIds: state.stageIds,
          assigneeId: estimateAssigneeId.value,
        });
        audienceEstimate.value = data.count;
      } catch {
        audienceEstimate.value = 0;
      }
    }, 500);
  },
  { deep: true }
);

const templatePayload = computed(() => {
  const template = selectedTemplate.value;
  const bodyText =
    findComponentByType(template, COMPONENT_TYPES.BODY)?.text ?? '';

  return {
    message: renderTemplatePreview(bodyText, state.processedParams.body ?? {}),
    template_params: {
      name: template.name,
      namespace: template.namespace ?? '',
      category: template.category ?? DEFAULT_CATEGORY,
      language: template.language ?? DEFAULT_LANGUAGE,
      processed_params: state.processedParams,
    },
  };
});

const sectionPayloads = {
  basic: () => ({ title: state.title, inbox_id: state.inboxId }),
  audience: () => ({ audience: audiencePayload.value }),
  delivery: () => deliveryPayload.value,
  template: () => templatePayload.value,
};

const scheduleButtonLabel = computed(() => {
  if (!isEditMode.value || !state.scheduledAt)
    return t('CAMPAIGN.WHATSAPP.FORM.SCHEDULE');

  const date = new Intl.DateTimeFormat(locale.value, {
    day: '2-digit',
    month: '2-digit',
    year: '2-digit',
  })
    .formatToParts(new Date(state.scheduledAt))
    .filter(part => part.type !== 'literal')
    .map(part => part.value)
    .join(' / ');

  return t('CAMPAIGN.WHATSAPP.FORM.SCHEDULED_FOR', { date });
});

const isScheduleDirty = computed(
  () => state.scheduledAt !== savedState.value.scheduledAt
);

const isScheduleInPast = computed(
  () => state.scheduledAt < toDateTimeInput(Date.now() / 1000)
);

onMounted(() => store.dispatch('agents/get'));

onActivated(() => {
  if (!isEditMode.value) resetForm();
});

const handleBreadcrumbClick = ({ routeName }) =>
  router.push({ name: routeName });

const handleDiscard = section => {
  SECTION_FIELDS[section].forEach(field => {
    state[field] = snapshot(savedState.value[field]);
  });
};

const handleUpdate = async payload => {
  try {
    await store.dispatch('campaigns/update', {
      id: campaign.value.id,
      ...payload,
    });
    useAlert(t('CAMPAIGN.WHATSAPP.FORM.API.UPDATE_SUCCESS'));
    return true;
  } catch {
    useAlert(t('CAMPAIGN.WHATSAPP.FORM.API.UPDATE_ERROR'));
    return false;
  }
};

// A campaign that does not exist yet has nothing to persist, so saving a
// section only confirms its values until the campaign is scheduled.
const handleSectionSave = async section => {
  const submitted = snapshot(state);
  const payload = snapshot(sectionPayloads[section]());
  if (isEditMode.value && !(await handleUpdate(payload))) return;
  commitSection(section, submitted);
};

const handleCreate = async scheduledAt => {
  try {
    await store.dispatch('campaigns/create', {
      title: state.title,
      inbox_id: state.inboxId,
      audience: audiencePayload.value,
      scheduled_at: scheduledAt,
      ...deliveryPayload.value,
      ...templatePayload.value,
    });
    useTrack(CAMPAIGNS_EVENTS.CREATE_CAMPAIGN, {
      type: CAMPAIGN_TYPES.ONE_OFF,
    });
    useAlert(t('CAMPAIGN.WHATSAPP.FORM.API.CREATE_SUCCESS'));
    resetForm();
    router.push({ name: 'campaigns_whatsapp_index' });
  } catch {
    useAlert(t('CAMPAIGN.WHATSAPP.FORM.API.CREATE_ERROR'));
  }
};

const handleSchedule = () =>
  handleCreate(new Date(state.scheduledAt).toISOString());

// Without a date the backend schedules the campaign for now, so the next scheduler run sends it.
const handleSendNow = () => handleCreate(null);

const handleCancelReschedule = () => {
  state.scheduledAt = savedState.value.scheduledAt;
};

const handleReschedule = async () => {
  const scheduledAt = state.scheduledAt;
  if (await handleUpdate({ scheduled_at: new Date(scheduledAt).toISOString() }))
    savedState.value = { ...savedState.value, scheduledAt };
};
</script>

<template>
  <div class="w-full h-full px-6 overflow-y-auto bg-n-surface-1">
    <header
      class="flex items-center justify-between w-full h-20 max-w-5xl gap-3 mx-auto"
    >
      <Breadcrumb :items="breadcrumbItems" @click="handleBreadcrumbClick" />
      <div class="flex items-center gap-2">
        <span v-tooltip.top="t('CAMPAIGN.WHATSAPP.FORM.LIVE_TEST_TOOLTIP')">
          <Button
            variant="faded"
            color="slate"
            size="sm"
            disabled
            :label="t('CAMPAIGN.WHATSAPP.FORM.LIVE_TEST')"
          />
        </span>
        <Button
          v-if="!isEditMode"
          variant="outline"
          color="slate"
          size="sm"
          :label="t('CAMPAIGN.WHATSAPP.FORM.SEND_NOW')"
          :disabled="!isValid"
          :is-loading="uiFlags.isCreating"
          @click="handleSendNow"
        />
        <SchedulePopover
          v-model="state.scheduledAt"
          :button-label="scheduleButtonLabel"
          :confirm-label="t('CAMPAIGN.WHATSAPP.FORM.SCHEDULE_POPOVER.CREATE')"
          :variant="isEditMode ? 'outline' : 'solid'"
          :color="isEditMode ? 'slate' : 'blue'"
          :show-actions="!isEditMode"
          :is-disabled="!isValid"
          :is-loading="uiFlags.isCreating"
          @confirm="handleSchedule"
        />
        <template v-if="isEditMode">
          <Button
            variant="faded"
            color="slate"
            size="sm"
            :label="t('CAMPAIGN.WHATSAPP.FORM.SCHEDULE_POPOVER.CANCEL')"
            :disabled="!isScheduleDirty"
            @click="handleCancelReschedule"
          />
          <Button
            size="sm"
            :label="t('CAMPAIGN.WHATSAPP.FORM.RESCHEDULE')"
            :is-loading="uiFlags.isUpdating"
            :disabled="
              !isScheduleDirty || isScheduleInPast || uiFlags.isUpdating
            "
            @click="handleReschedule"
          />
        </template>
      </div>
    </header>

    <div
      class="grid items-start w-full max-w-5xl grid-cols-1 gap-6 pb-6 mx-auto lg:grid-cols-[minmax(0,1.25fr)_minmax(0,1fr)]"
    >
      <div class="flex flex-col gap-6">
        <SectionCard
          :title="t('CAMPAIGN.WHATSAPP.FORM.BASIC_SETTINGS.TITLE')"
          :is-dirty="isSectionDirty('basic')"
          :is-saving="uiFlags.isUpdating"
          :is-save-disabled="!state.title || !state.inboxId"
          @discard="handleDiscard('basic')"
          @save="handleSectionSave('basic')"
        >
          <BasicSettingsFields
            v-model:title="state.title"
            v-model:inbox-id="state.inboxId"
            :inboxes="whatsAppInboxes"
            :is-inbox-disabled="isEditMode"
          />
        </SectionCard>

        <SectionCard
          :title="t('CAMPAIGN.WHATSAPP.FORM.AUDIENCE.TITLE')"
          :is-dirty="isSectionDirty('audience')"
          :is-saving="uiFlags.isUpdating"
          :is-save-disabled="!hasAudience"
          @discard="handleDiscard('audience')"
          @save="handleSectionSave('audience')"
        >
          <div class="flex flex-col gap-2 mb-4">
            <span class="text-sm font-medium text-n-slate-12">
              {{ t('CAMPAIGN.WHATSAPP.CREATE.FORM.TARGET_TYPE.LABEL') }}
            </span>
            <div class="flex gap-4">
              <label
                v-for="target in ['contacts', 'conversations']"
                :key="target"
                class="flex items-center gap-2"
                :class="
                  isTargetLocked
                    ? 'cursor-not-allowed opacity-60'
                    : 'cursor-pointer'
                "
              >
                <input
                  v-model="state.targetType"
                  type="radio"
                  name="targetType"
                  :value="target"
                  :disabled="isTargetLocked"
                  class="size-4 accent-n-blue-9"
                />
                <span class="text-sm text-n-slate-12">
                  {{
                    t(
                      `CAMPAIGN.WHATSAPP.CREATE.FORM.TARGET_TYPE.${target.toUpperCase()}`
                    )
                  }}
                </span>
              </label>
            </div>
            <span v-if="isTargetLocked" class="text-xs text-n-slate-11">
              {{ t('CAMPAIGN.WHATSAPP.CREATE.FORM.TARGET_TYPE.LOCKED') }}
            </span>
          </div>
          <AudienceFields
            v-model="state.audienceIds"
            v-model:stage-ids="state.stageIds"
            :labels="labels"
            :messaging-tier="messagingTier"
            :is-limited-to-one-agent="onlyOwnLeads"
          />
          <CampaignLeadScope
            v-model="state.leadScope"
            :owner-name="leadOwnerName"
          />
          <div
            v-if="audienceEstimate > 0"
            class="flex items-center gap-2 px-3 py-2 mt-4 rounded-lg bg-n-alpha-2"
          >
            <span class="i-lucide-users text-n-slate-11 size-4" />
            <span class="text-sm text-n-slate-11">
              {{
                t('CAMPAIGN.WHATSAPP.CREATE.FORM.AUDIENCE_ESTIMATE', {
                  count: audienceEstimate,
                })
              }}
            </span>
          </div>
        </SectionCard>

        <SectionCard
          :title="t('CAMPAIGN.WHATSAPP.FORM.DELIVERY.TITLE')"
          :is-dirty="isSectionDirty('delivery')"
          :is-saving="uiFlags.isUpdating"
          :is-save-disabled="!isDeliveryValid"
          @discard="handleDiscard('delivery')"
          @save="handleSectionSave('delivery')"
        >
          <div class="flex flex-col gap-4">
            <Input
              v-model="state.cadenceInterval"
              type="number"
              min="1"
              :label="t('CAMPAIGN.WHATSAPP.CREATE.FORM.CADENCE_INTERVAL.LABEL')"
              :placeholder="
                t('CAMPAIGN.WHATSAPP.CREATE.FORM.CADENCE_INTERVAL.PLACEHOLDER')
              "
            />
            <Input
              v-model="state.pauseAfter"
              type="number"
              min="1"
              :label="t('CAMPAIGN.WHATSAPP.CREATE.FORM.PAUSE_AFTER.LABEL')"
              :placeholder="
                t('CAMPAIGN.WHATSAPP.CREATE.FORM.PAUSE_AFTER.PLACEHOLDER')
              "
              :message="t('CAMPAIGN.WHATSAPP.CREATE.FORM.PAUSE_AFTER.HINT')"
            />
          </div>
        </SectionCard>

        <SectionCard
          :title="t('CAMPAIGN.WHATSAPP.FORM.TEMPLATE.TITLE')"
          :is-dirty="isSectionDirty('template')"
          :is-saving="uiFlags.isUpdating"
          :is-save-disabled="!isTemplateComplete"
          @discard="handleDiscard('template')"
          @save="handleSectionSave('template')"
        >
          <TemplateFields
            v-model:template-id="state.templateId"
            v-model:processed-params="state.processedParams"
            :templates="templates"
            :has-inbox="!!state.inboxId"
          />
        </SectionCard>
      </div>

      <div class="flex flex-col gap-6">
        <AccountInformationCard :health-data="healthData" />
        <MessagePreviewCard
          :template="selectedTemplate"
          :processed-params="state.processedParams"
        />
      </div>
    </div>
  </div>
</template>
