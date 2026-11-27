import { flushPromises, shallowMount } from '@vue/test-utils';
import { ref } from 'vue';
import WhatsAppLiteCampaignForm from '../WhatsAppLiteCampaignForm.vue';
import Input from 'dashboard/components-next/input/Input.vue';
import Button from 'dashboard/components-next/button/Button.vue';
import ComboBox from 'dashboard/components-next/combobox/ComboBox.vue';
import TagMultiSelectComboBox from 'dashboard/components-next/combobox/TagMultiSelectComboBox.vue';
import CampaignStageSelect from 'dashboard/components-next/Campaigns/CampaignStageSelect.vue';
import TextArea from 'dashboard/components-next/textarea/TextArea.vue';

const getters = {
  'campaigns/getUIFlags': ref({ isCreating: false }),
  'labels/getLabels': ref([{ id: 7, title: 'vip' }]),
  'inboxes/getWhatsAppLiteInboxes': ref([{ id: 3, name: 'Lite' }]),
  'pipelines/getPipelines': ref([]),
};
vi.mock('dashboard/composables/store', () => ({
  useMapGetter: key => getters[key],
  useStore: () => ({ dispatch: vi.fn() }),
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
});
