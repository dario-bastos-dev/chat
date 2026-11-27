<script setup>
import { computed } from 'vue';
import { useMapGetter } from 'dashboard/composables/store';

import TagMultiSelectComboBox from 'dashboard/components-next/combobox/TagMultiSelectComboBox.vue';

defineProps({
  placeholder: {
    type: String,
    default: '',
  },
});

const stageIds = defineModel({ type: Array, default: () => [] });

const pipelines = useMapGetter('pipelines/getPipelines');

// Different pipelines often share stage names, so each option carries its pipeline.
const stageOptions = computed(() =>
  pipelines.value.flatMap(pipeline =>
    (pipeline.stages ?? []).map(stage => ({
      value: stage.id,
      label: `${pipeline.name} › ${stage.name}`,
    }))
  )
);
</script>

<template>
  <TagMultiSelectComboBox
    v-model="stageIds"
    :options="stageOptions"
    :placeholder="placeholder"
  />
</template>
