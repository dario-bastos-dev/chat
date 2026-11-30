import { flushPromises, shallowMount } from '@vue/test-utils';
import AudienceFields from '../AudienceFields.vue';
import ContactAPI from 'dashboard/api/contacts';

vi.mock('dashboard/api/contacts', () => ({ default: { get: vi.fn() } }));
vi.mock('vue-i18n', () => ({ useI18n: () => ({ t: key => key }) }));

const SELECTED_COUNT = 'CAMPAIGN.WHATSAPP.FORM.AUDIENCE.SELECTED_COUNT';

const mountWithLabel = async props => {
  const wrapper = shallowMount(AudienceFields, {
    props: {
      labels: [{ id: 2, title: 'vip', color: '#fff' }],
      modelValue: [2],
      ...props,
    },
  });
  await flushPromises();
  return wrapper;
};

describe('AudienceFields', () => {
  beforeEach(() => {
    ContactAPI.get.mockResolvedValue({ data: { meta: { count: 5 } } });
  });

  it('shows how many contacts have the selected labels', async () => {
    const wrapper = await mountWithLabel();

    expect(wrapper.text()).toContain(SELECTED_COUNT);
  });

  it('hides that count when only the leads of one agent receive the campaign', async () => {
    const wrapper = await mountWithLabel({ isLimitedToOneAgent: true });

    expect(wrapper.text()).not.toContain(SELECTED_COUNT);
  });
});
