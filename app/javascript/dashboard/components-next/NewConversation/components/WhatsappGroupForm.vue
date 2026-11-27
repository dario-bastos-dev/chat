<script setup>
import { ref, reactive, computed } from 'vue';
import { useI18n } from 'vue-i18n';
import { useRouter } from 'vue-router';
import { useAlert } from 'dashboard/composables';
import InboxesAPI from 'dashboard/api/inboxes';

import Button from 'dashboard/components-next/button/Button.vue';
import Select from 'dashboard/components-next/select/Select.vue';
import InlineInput from 'dashboard/components-next/inline-input/InlineInput.vue';
import GroupMembersInput from 'dashboard/components-next/whatsapp/group/GroupMembersInput.vue';
import GroupInviteList from 'dashboard/components-next/whatsapp/group/GroupInviteList.vue';

// Creates a WhatsApp group on one of the Evolution GO inboxes that work groups, with the agent's
// number as its admin. Whoever WhatsApp keeps out of the group is listed afterwards, so the agent
// can send them the invite link instead.
const props = defineProps({
  inboxes: { type: Array, required: true },
});

const emit = defineEmits(['discard', 'created']);

// WhatsApp caps a group subject at 100 characters.
const MAX_NAME_LENGTH = 100;

const { t } = useI18n();
const router = useRouter();

const state = reactive({
  inboxId: props.inboxes[0]?.id ?? '',
  name: '',
  members: [],
  description: '',
  message: '',
});
const isCreating = ref(false);
const submitted = ref(false);
// Set once the group exists and someone was left out of it.
const created = ref(null);

const inboxOptions = computed(() =>
  props.inboxes.map(inbox => ({ value: inbox.id, label: inbox.name }))
);

const isNameMissing = computed(() => submitted.value && !state.name.trim());
const areMembersMissing = computed(
  () => submitted.value && !state.members.length
);

const openConversation = conversationId => {
  router.push({
    name: 'inbox_conversation',
    params: { conversation_id: conversationId },
  });
};

const finish = conversationId => {
  openConversation(conversationId);
  emit('created');
};

const createGroup = async () => {
  submitted.value = true;
  if (!state.name.trim() || !state.members.length) return;

  isCreating.value = true;
  try {
    const { data } = await InboxesAPI.createWhatsappGroup(state.inboxId, {
      name: state.name.trim(),
      participants: state.members,
      description: state.description,
      message: state.message,
    });
    useAlert(t('CONVERSATION.WHATSAPP_GROUP.CREATED'));
    if (data.not_added.length) {
      created.value = { id: data.id, notAdded: data.not_added };
    } else {
      finish(data.id);
    }
  } catch (error) {
    useAlert(
      error?.response?.data?.message ||
        t('CONVERSATION.WHATSAPP_GROUP.CREATE_ERROR')
    );
  } finally {
    isCreating.value = false;
  }
};
</script>

<template>
  <div
    class="w-full md:w-[42rem] flex flex-col bg-n-alpha-3 border border-n-strong shadow-sm backdrop-blur-[100px] rounded-xl min-w-0 max-h-[calc(100vh-8rem)] divide-y divide-n-strong"
  >
    <div v-if="created" class="flex flex-col gap-3 px-4 py-3 overflow-y-auto">
      <GroupInviteList
        :conversation-id="created.id"
        :phone-numbers="created.notAdded"
      />
      <div class="flex justify-end">
        <Button
          :label="t('CONVERSATION.WHATSAPP_GROUP.OPEN_GROUP')"
          size="sm"
          @click="finish(created.id)"
        />
      </div>
    </div>
    <template v-else>
      <div class="flex-1 overflow-y-auto divide-y divide-n-strong">
        <div class="flex items-center gap-3 px-4 py-3">
          <label class="text-sm font-medium text-n-slate-11 whitespace-nowrap">
            {{ t('CONVERSATION.WHATSAPP_GROUP.INBOX_LABEL') }}
          </label>
          <Select
            v-model="state.inboxId"
            :options="inboxOptions"
            :aria-label="t('CONVERSATION.WHATSAPP_GROUP.INBOX_LABEL')"
          />
        </div>
        <div class="flex items-baseline w-full h-8 gap-3 px-4 py-3">
          <InlineInput
            v-model="state.name"
            :label="t('CONVERSATION.WHATSAPP_GROUP.NAME_LABEL')"
            :placeholder="t('CONVERSATION.WHATSAPP_GROUP.NAME_PLACEHOLDER')"
            :max-length="MAX_NAME_LENGTH"
            focus-on-mount
            :custom-input-class="
              isNameMissing
                ? 'placeholder:!text-n-ruby-9 dark:placeholder:!text-n-ruby-9'
                : ''
            "
          />
        </div>
        <div class="flex items-baseline gap-3 px-4 py-3 min-h-7">
          <label class="text-sm font-medium text-n-slate-11 whitespace-nowrap">
            {{ t('CONVERSATION.WHATSAPP_GROUP.MEMBERS_LABEL') }}
          </label>
          <GroupMembersInput
            v-model="state.members"
            :has-error="areMembersMissing"
          />
        </div>
        <div class="flex items-baseline w-full h-8 gap-3 px-4 py-3">
          <InlineInput
            v-model="state.description"
            :label="t('CONVERSATION.WHATSAPP_GROUP.DESCRIPTION_LABEL')"
            :placeholder="
              t('CONVERSATION.WHATSAPP_GROUP.DESCRIPTION_PLACEHOLDER')
            "
          />
        </div>
        <div class="px-4 py-3">
          <textarea
            v-model="state.message"
            :aria-label="t('CONVERSATION.WHATSAPP_GROUP.MESSAGE_PLACEHOLDER')"
            :placeholder="t('CONVERSATION.WHATSAPP_GROUP.MESSAGE_PLACEHOLDER')"
            rows="4"
            class="flex w-full reset-base text-sm p-0 resize-none !rounded-none !bg-transparent !border-0 !outline-0 !mb-0 placeholder:text-n-slate-10 text-n-slate-12"
          />
        </div>
      </div>
      <div class="flex items-center justify-end gap-2 px-4 py-3">
        <Button
          :label="t('CONVERSATION.WHATSAPP_GROUP.DISCARD')"
          variant="faded"
          color="slate"
          size="sm"
          @click="emit('discard')"
        />
        <Button
          :label="t('CONVERSATION.WHATSAPP_GROUP.CREATE')"
          size="sm"
          :is-loading="isCreating"
          :disabled="isCreating"
          @click="createGroup"
        />
      </div>
    </template>
  </div>
</template>
