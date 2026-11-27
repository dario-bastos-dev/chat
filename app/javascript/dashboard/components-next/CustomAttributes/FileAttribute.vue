<!-- Attribute type "File": the value is the uploaded file's metadata -->
<script setup>
import { ref, computed } from 'vue';
import { useI18n } from 'vue-i18n';
import { useAlert } from 'dashboard/composables';
import { useMapGetter } from 'dashboard/composables/store';
import { uploadCustomAttributeFile } from 'dashboard/helper/uploadHelper';
import {
  checkFileSizeLimit,
  resolveMaximumFileUploadSize,
} from 'shared/helpers/FileHelper';

import Button from 'dashboard/components-next/button/Button.vue';

const props = defineProps({
  attribute: {
    type: Object,
    required: true,
  },
  isEditingView: {
    type: Boolean,
    default: false,
  },
  // The legacy sidebar attribute already renders its own delete action.
  showDelete: {
    type: Boolean,
    default: true,
  },
});

const emit = defineEmits(['update', 'delete']);

const { t } = useI18n();
const accountId = useMapGetter('getCurrentAccountId');
const globalConfig = useMapGetter('globalConfig/get');

const SAFE_LINK_PROTOCOLS = ['http:', 'https:'];

const fileInput = ref(null);
const isUploading = ref(false);

const file = computed(() => {
  const { value } = props.attribute;
  return value && typeof value === 'object' ? value : null;
});

// The value can be written through the API, so only http(s) URLs become links.
const fileHref = computed(() => {
  const url = file.value?.file_url;
  if (!url) return '';
  try {
    return SAFE_LINK_PROTOCOLS.includes(new URL(url).protocol) ? url : '';
  } catch {
    return '';
  }
});

const fileName = computed(
  () => file.value?.file_name || t('CUSTOM_ATTRIBUTES.FILE.UNNAMED')
);

const openFilePicker = () => {
  fileInput.value?.click();
};

const handleFileChange = async event => {
  const [selectedFile] = event.target.files;
  event.target.value = '';
  if (!selectedFile) return;

  const maximumUploadSize = resolveMaximumFileUploadSize(
    globalConfig.value?.maximumFileUploadSize
  );
  if (!checkFileSizeLimit(selectedFile, maximumUploadSize)) {
    useAlert(
      t('CUSTOM_ATTRIBUTES.FILE.SIZE_LIMIT', { size: maximumUploadSize })
    );
    return;
  }

  isUploading.value = true;
  try {
    const { fileUrl, blobId } = await uploadCustomAttributeFile(
      selectedFile,
      accountId.value
    );
    emit('update', {
      file_url: fileUrl,
      file_name: selectedFile.name,
      file_type: selectedFile.type,
      file_size: selectedFile.size,
      blob_id: blobId,
    });
  } catch (error) {
    useAlert(
      error?.response?.data?.error || t('CUSTOM_ATTRIBUTES.FILE.UPLOAD_ERROR')
    );
  } finally {
    isUploading.value = false;
  }
};
</script>

<template>
  <div
    class="flex items-center w-full min-w-0 gap-2"
    :class="{
      'justify-start': isEditingView,
      'justify-end': !isEditingView,
    }"
  >
    <input
      ref="fileInput"
      type="file"
      class="hidden"
      @change="handleFileChange"
    />

    <a
      v-if="file && fileHref"
      :href="fileHref"
      target="_blank"
      rel="noopener noreferrer"
      class="flex items-center min-w-0 gap-1 text-sm truncate text-n-blue-11 hover:text-n-brand hover:underline"
    >
      <span class="flex-shrink-0 i-lucide-paperclip size-3.5" />
      <span class="truncate">{{ fileName }}</span>
    </a>
    <span v-else-if="file" class="text-sm truncate text-n-slate-11">
      {{ fileName }}
    </span>

    <Button
      v-if="!file"
      variant="faded"
      color="slate"
      icon="i-lucide-upload"
      size="xs"
      :label="t('CUSTOM_ATTRIBUTES.FILE.UPLOAD')"
      :is-loading="isUploading"
      :disabled="isUploading"
      @click="openFilePicker"
    />

    <div v-else class="flex items-center flex-shrink-0 gap-1">
      <Button
        v-tooltip="t('CUSTOM_ATTRIBUTES.FILE.REPLACE')"
        variant="faded"
        color="slate"
        icon="i-lucide-upload"
        size="xs"
        :is-loading="isUploading"
        :disabled="isUploading"
        @click="openFilePicker"
      />
      <Button
        v-if="showDelete"
        variant="faded"
        color="ruby"
        icon="i-lucide-trash"
        size="xs"
        :disabled="isUploading"
        @click="emit('delete')"
      />
    </div>
  </div>
</template>
