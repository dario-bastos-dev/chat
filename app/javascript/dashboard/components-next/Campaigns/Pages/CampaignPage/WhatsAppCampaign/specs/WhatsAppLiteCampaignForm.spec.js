import { flushPromises, shallowMount } from '@vue/test-utils';
import { ref } from 'vue';
import WhatsAppLiteCampaignForm from '../WhatsAppLiteCampaignForm.vue';
import Input from 'dashboard/components-next/input/Input.vue';
import Button from 'dashboard/components-next/button/Button.vue';
import ComboBox from 'dashboard/components-next/combobox/ComboBox.vue';
import TagMultiSelectComboBox from 'dashboard/components-next/combobox/TagMultiSelectComboBox.vue';
import CampaignLeadScope from 'dashboard/components-next/Campaigns/CampaignLeadScope.vue';
import CampaignStageSelect from 'dashboard/components-next/Campaigns/CampaignStageSelect.vue';
import TextArea from 'dashboard/components-next/textarea/TextArea.vue';
import CampaignsAPI from 'dashboard/api/campaigns';

const CURRENT_USER_ID = 42;
const ESTIMATE_DELAY = 500;
const isAdmin = ref(true);

const getters = {
  'campaigns/getUIFlags': ref({ isCreating: false }),
  'labels/getLabels': ref([{ id: 7, title: 'vip' }]),
  'inboxes/getWhatsAppLiteInboxes': ref([{ id: 3, name: 'Lite' }]),
  getCurrentUserID: ref(CURRENT_USER_ID),
};
vi.mock('dashboard/composables/store', () => ({
  useMapGetter: key => getters[key],
}));
vi.mock('dashboard/composables/useAdmin', () => ({
  useAdmin: () => ({ isAdmin }),
}));
vi.mock('dashboard/api/campaigns', () => ({
  default: {
    getAudienceEstimate: vi.fn().mockResolvedValue({ data: { count: 1 } }),
  },
}));
vi.mock('vue-i18n', () => ({ useI18n: () => ({ t: key => key }) }));

const LABEL_ID = 7;
const STAGE_ID = 12;

const fillForm = async (wrapper, { labelIds = [], stageIds = [] } = {}) => {
  const titleInput = wrapper
    .findAllComponents(Input)
    .find(input => input.props('label').endsWith('TITLE.LABEL'));
  titleInput.vm.$emit('update:modelValue', 'Promo');
  wrapper.findComponent(ComboBox).vm.$emit('update:modelValue', 3);
  wrapper.findComponent(TextArea).vm.$emit('update:modelValue', 'Olá!');
  wrapper
    .findComponent(TagMultiSelectComboBox)
    .vm.$emit('update:modelValue', labelIds);
  wrapper
    .findComponent(CampaignStageSelect)
    .vm.$emit('update:modelValue', stageIds);
  await flushPromises();
};

const attachFile = async (wrapper, file) => {
  const fileInput = wrapper.find('input[type="file"]');
  Object.defineProperty(fileInput.element, 'files', { value: [file] });
  await fileInput.trigger('change');
};

const selectedLeadScope = wrapper =>
  wrapper.findComponent(CampaignLeadScope).props('modelValue');

const selectLeadScope = async (wrapper, scope) => {
  wrapper.findComponent(CampaignLeadScope).vm.$emit('update:modelValue', scope);
  await flushPromises();
};

const submitButton = wrapper =>
  wrapper
    .findAllComponents(Button)
    .find(button => button.props('label').endsWith('BUTTONS.CREATE'));

const submit = async wrapper => {
  await wrapper.find('form').trigger('submit');
  await flushPromises();
  return wrapper.emitted('submit')?.[0]?.[0];
};

describe('WhatsAppLiteCampaignForm', () => {
  beforeEach(() => {
    isAdmin.value = true;
  });

  afterEach(() => {
    vi.useRealTimers();
  });

  it('sends the labels and the CRM stages in the audience', async () => {
    const wrapper = shallowMount(WhatsAppLiteCampaignForm);
    await fillForm(wrapper, { labelIds: [LABEL_ID], stageIds: [STAGE_ID] });

    const payload = await submit(wrapper);

    expect(payload.audience).toEqual([
      { type: 'Target', value: 'contacts' },
      { id: LABEL_ID, type: 'Label' },
      { id: STAGE_ID, type: 'Stage' },
    ]);
  });

  it('accepts an audience made of CRM stages alone', async () => {
    const wrapper = shallowMount(WhatsAppLiteCampaignForm);
    await fillForm(wrapper, { stageIds: [STAGE_ID] });

    expect(submitButton(wrapper).vm.$attrs.disabled).toBe(false);
    const payload = await submit(wrapper);

    expect(payload.audience).toEqual([
      { type: 'Target', value: 'contacts' },
      { id: STAGE_ID, type: 'Stage' },
    ]);
  });

  it('keeps the campaign from being created without labels or stages', async () => {
    const wrapper = shallowMount(WhatsAppLiteCampaignForm);
    await fillForm(wrapper);

    expect(submitButton(wrapper).vm.$attrs.disabled).toBe(true);
    expect(await submit(wrapper)).toBeUndefined();
  });

  it('sends the audience as indexed form fields when a file is attached', async () => {
    const wrapper = shallowMount(WhatsAppLiteCampaignForm);
    const file = new File(['img'], 'promo.png', { type: 'image/png' });
    await fillForm(wrapper, { labelIds: [LABEL_ID], stageIds: [STAGE_ID] });
    await attachFile(wrapper, file);

    const formData = await submit(wrapper);

    expect(formData).toBeInstanceOf(FormData);
    expect([...formData.entries()]).toEqual(
      expect.arrayContaining([
        ['campaign[audience][0][type]', 'Target'],
        ['campaign[audience][0][value]', 'contacts'],
        ['campaign[audience][1][id]', String(LABEL_ID)],
        ['campaign[audience][1][type]', 'Label'],
        ['campaign[audience][2][id]', String(STAGE_ID)],
        ['campaign[audience][2][type]', 'Stage'],
        ['campaign[trigger_rules][attachment_file_type]', 'image'],
      ])
    );
    expect(formData.get('campaign[attachments][]').name).toBe('promo.png');
  });

  it('reaches only the leads of the agent by default', async () => {
    isAdmin.value = false;
    const wrapper = shallowMount(WhatsAppLiteCampaignForm);
    await fillForm(wrapper, { stageIds: [STAGE_ID] });

    expect(selectedLeadScope(wrapper)).toBe('own');
    const payload = await submit(wrapper);

    expect(payload.audience).toEqual([
      { type: 'Target', value: 'contacts' },
      { id: STAGE_ID, type: 'Stage' },
      { type: 'Assignee' },
    ]);
  });

  it('lets the agent reach every lead', async () => {
    isAdmin.value = false;
    const wrapper = shallowMount(WhatsAppLiteCampaignForm);
    await fillForm(wrapper, { stageIds: [STAGE_ID] });
    await selectLeadScope(wrapper, 'all');

    const payload = await submit(wrapper);

    expect(payload.audience).toEqual([
      { type: 'Target', value: 'contacts' },
      { id: STAGE_ID, type: 'Stage' },
    ]);
  });

  it('reaches every lead by default for an administrator, who can still pick their own', async () => {
    const wrapper = shallowMount(WhatsAppLiteCampaignForm);
    await fillForm(wrapper, { labelIds: [LABEL_ID] });

    expect(selectedLeadScope(wrapper)).toBe('all');
    await selectLeadScope(wrapper, 'own');
    const payload = await submit(wrapper);

    expect(payload.audience).toContainEqual({ type: 'Assignee' });
  });

  it('still requires labels or stages when only the own leads are reached', async () => {
    isAdmin.value = false;
    const wrapper = shallowMount(WhatsAppLiteCampaignForm);
    await fillForm(wrapper);

    expect(submitButton(wrapper).vm.$attrs.disabled).toBe(true);
  });

  it('limits the audience to the own leads when a file is attached', async () => {
    isAdmin.value = false;
    const wrapper = shallowMount(WhatsAppLiteCampaignForm);
    await fillForm(wrapper, { stageIds: [STAGE_ID] });
    await attachFile(
      wrapper,
      new File(['img'], 'promo.png', { type: 'image/png' })
    );

    const formData = await submit(wrapper);

    expect(formData.get('campaign[audience][2][type]')).toBe('Assignee');
  });

  it('updates the estimate when the choice of leads changes', async () => {
    vi.useFakeTimers();
    isAdmin.value = false;
    const wrapper = shallowMount(WhatsAppLiteCampaignForm);
    await fillForm(wrapper, { stageIds: [STAGE_ID] });
    await vi.advanceTimersByTimeAsync(ESTIMATE_DELAY);

    expect(CampaignsAPI.getAudienceEstimate).toHaveBeenLastCalledWith(
      expect.objectContaining({ assigneeId: CURRENT_USER_ID })
    );

    await selectLeadScope(wrapper, 'all');
    await vi.advanceTimersByTimeAsync(ESTIMATE_DELAY);

    expect(CampaignsAPI.getAudienceEstimate).toHaveBeenCalledTimes(2);
    expect(CampaignsAPI.getAudienceEstimate).toHaveBeenLastCalledWith(
      expect.objectContaining({ assigneeId: null })
    );
  });
});
