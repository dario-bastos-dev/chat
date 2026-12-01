import { flushPromises, mount } from '@vue/test-utils';
import { createStore } from 'vuex';
import Draggable from 'vuedraggable';
import PipelineSettings from '../PipelineSettings.vue';

vi.mock('dashboard/composables', () => ({ useAlert: vi.fn() }));

const ACTIVE_GROUP_INDEX = 1;

const buildPipeline = () => ({
  id: 7,
  name: 'Legal',
  is_default: true,
  visibility: 'public',
  lost_reasons: [],
  allowed_team_ids: [],
  stages: [
    { id: 1, name: 'Waiting', stage_type: 'not_started', position: 1 },
    { id: 2, name: 'Notary', stage_type: 'active', position: 2 },
    { id: 3, name: 'Started', stage_type: 'active', position: 3 },
    { id: 4, name: 'Signature', stage_type: 'active', position: 4 },
    { id: 5, name: 'Finished', stage_type: 'done', position: 5 },
    { id: 6, name: 'Gave up', stage_type: 'closed', position: 6 },
  ],
});

describe('PipelineSettings', () => {
  let updatePipeline;

  const openEditModal = async () => {
    const store = createStore({
      getters: {
        'pipelines/getPipelines': () => [buildPipeline()],
        'teams/getTeams': () => [],
      },
      actions: {
        'pipelines/get': vi.fn(),
        'pipelines/update': (_context, payload) => updatePipeline(payload),
      },
    });
    const wrapper = mount(PipelineSettings, {
      global: {
        plugins: [store],
        mocks: { $t: key => key },
        stubs: {
          BaseSettingsHeader: true,
          FluentIcon: true,
          SettingsLayout: { template: '<div><slot name="body" /></div>' },
          NextButton: {
            props: ['icon'],
            template: '<button type="button" :data-icon="icon" />',
          },
        },
      },
    });
    await flushPromises();
    await wrapper.find('[data-icon="i-woot-edit-pen"]').trigger('click');
    return wrapper;
  };

  const activeGroup = wrapper =>
    wrapper.findAllComponents(Draggable)[ACTIVE_GROUP_INDEX];

  const save = async wrapper => {
    await wrapper.find('form').trigger('submit');
    await flushPromises();
    return updatePipeline.mock.calls[0][0].stages_attributes;
  };

  beforeEach(() => {
    updatePipeline = vi.fn().mockResolvedValue({});
  });

  it('saves the order in which the stages were dragged', async () => {
    const wrapper = await openEditModal();
    const [notary, started, signature] =
      activeGroup(wrapper).props('modelValue');

    activeGroup(wrapper).vm.$emit('update:modelValue', [
      signature,
      notary,
      started,
    ]);
    const stages = await save(wrapper);

    expect(stages.map(({ id, position }) => [id, position])).toEqual([
      [1, 1],
      [4, 2],
      [2, 3],
      [3, 4],
      [5, 5],
      [6, 6],
    ]);
  });

  it('keeps a new active stage before the done and closed stages', async () => {
    const wrapper = await openEditModal();

    await wrapper
      .find('[title="CRM.PIPELINES.SETTINGS.ADD_STAGE"]')
      .trigger('click');
    const stages = await save(wrapper);

    expect(stages.map(({ id }) => id)).toEqual([1, 2, 3, 4, undefined, 5, 6]);
  });
});
