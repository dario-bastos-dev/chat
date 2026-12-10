<script setup>
import { computed } from 'vue';
import { useI18n } from 'vue-i18n';
import { CAMPAIGN_LEAD_SCOPES } from 'shared/constants/campaign';

const props = defineProps({
  // Set when the leads belong to another agent instead of the current user.
  ownerName: {
    type: String,
    default: '',
  },
});

const leadScope = defineModel({ type: String, required: true });

const { t } = useI18n();

const options = computed(() => [
  {
    value: CAMPAIGN_LEAD_SCOPES.OWN,
    label: props.ownerName
      ? t('CAMPAIGN.LEAD_SCOPE.OWNED_BY', { name: props.ownerName })
      : t('CAMPAIGN.LEAD_SCOPE.OWN'),
  },
  { value: CAMPAIGN_LEAD_SCOPES.ALL, label: t('CAMPAIGN.LEAD_SCOPE.ALL') },
]);
</script>

<template>
  <div class="flex flex-col gap-2">
    <span class="text-sm font-medium text-n-slate-12">
      {{ t('CAMPAIGN.LEAD_SCOPE.LABEL') }}
    </span>
    <div class="flex gap-4">
      <label
        v-for="option in options"
        :key="option.value"
        class="flex items-center gap-2 cursor-pointer"
      >
        <input
          v-model="leadScope"
          type="radio"
          name="campaignLeadScope"
          :value="option.value"
          class="size-4 accent-n-blue-9"
        />
        <span class="text-sm text-n-slate-12">{{ option.label }}</span>
      </label>
    </div>
    <p class="text-xs text-n-slate-10">
      {{
        ownerName
          ? t('CAMPAIGN.LEAD_SCOPE.OWNED_BY_HINT', { name: ownerName })
          : t('CAMPAIGN.LEAD_SCOPE.HINT')
      }}
    </p>
  </div>
</template>
