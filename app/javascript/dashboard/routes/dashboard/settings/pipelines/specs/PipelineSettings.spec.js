import { flushPromises, mount } from '@vue/test-utils';
import { createStore } from 'vuex';
import Draggable from 'vuedraggable';
import { useAlert } from 'dashboard/composables';
import DeleteModal from 'dashboard/components/widgets/modal/DeleteModal.vue';
import Modal from 'dashboard/components/Modal.vue';
import ModalHeader from 'dashboard/components/ModalHeader.vue';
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
  let wrapper;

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
    wrapper = mount(PipelineSettings, {
      global: {
        plugins: [store],
        mocks: {
          $t: (key, params) =>
            params?.stages ? `${key}: ${params.stages}` : key,
        },
        stubs: {
          BaseSettingsHeader: true,
          FluentIcon: true,
          // The real modals, so that closing them behaves as in the app.
          WootModal: Modal,
          WootModalHeader: ModalHeader,
          WootDeleteModal: DeleteModal,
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
  };

  const activeGroup = () =>
    wrapper.findAllComponents(Draggable)[ACTIVE_GROUP_INDEX];

  const activeStageIds = () =>
    activeGroup()
      .props('modelValue')
      .map(({ id }) => id);

  const removeActiveStage = index =>
    activeGroup().findAll('button')[index].trigger('click');

  const undoRemoval = () =>
    wrapper.find('[data-test-id="undo-stage-removal"]').trigger('click');

  const submit = async () => {
    await wrapper.find('form').trigger('submit');
    await flushPromises();
  };

  const confirmation = () => wrapper.findComponent(DeleteModal);

  const confirmRemoval = async () => {
    await confirmation().find('button[type="submit"]').trigger('click');
    await flushPromises();
  };

  const savedStages = () => updatePipeline.mock.lastCall[0].stages_attributes;

  beforeEach(() => {
    updatePipeline = vi.fn().mockResolvedValue({});
  });

  afterEach(() => {
    // Each open modal listens to the document, so it must not outlive its test.
    wrapper.unmount();
  });

  it('saves the order in which the stages were dragged', async () => {
    await openEditModal();
    const [notary, started, signature] = activeGroup().props('modelValue');

    activeGroup().vm.$emit('update:modelValue', [signature, notary, started]);
    await submit();

    expect(savedStages().map(({ id, position }) => [id, position])).toEqual([
      [1, 1],
      [4, 2],
      [2, 3],
      [3, 4],
      [5, 5],
      [6, 6],
    ]);
  });

  it('keeps a new active stage before the done and closed stages', async () => {
    await openEditModal();

    await wrapper
      .find('[title="CRM.PIPELINES.SETTINGS.ADD_STAGE"]')
      .trigger('click');
    await submit();

    expect(savedStages().map(({ id }) => id)).toEqual([
      1,
      2,
      3,
      4,
      undefined,
      5,
      6,
    ]);
  });

  describe('when a saved stage is removed', () => {
    beforeEach(async () => {
      await openEditModal();
      await removeActiveStage(1);
    });

    it('names the stage and saves nothing before the confirmation', async () => {
      await submit();

      expect(confirmation().text()).toContain('Started');
      expect(updatePipeline).not.toHaveBeenCalled();
    });

    it('deletes the stage after the confirmation', async () => {
      await submit();
      await confirmRemoval();

      expect(savedStages().map(({ id, position }) => [id, position])).toEqual([
        [1, 1],
        [2, 2],
        [4, 3],
        [5, 4],
        [6, 5],
        [3, undefined],
      ]);
      expect(savedStages()).toContainEqual({ id: 3, _destroy: true });
      expect(wrapper.find('form').exists()).toBe(false);
    });

    it('goes back to the edits when the confirmation is cancelled', async () => {
      await wrapper.find('input[type="text"]').setValue('Renamed');
      await submit();
      await confirmation().find('button[type="reset"]').trigger('click');

      expect(confirmation().exists()).toBe(false);
      expect(wrapper.find('input[type="text"]').element.value).toBe('Renamed');
      expect(updatePipeline).not.toHaveBeenCalled();
    });

    it('goes back to the edits when Escape closes the confirmation', async () => {
      await wrapper.find('input[type="text"]').setValue('Renamed');
      await submit();
      document.dispatchEvent(new KeyboardEvent('keydown', { code: 'Escape' }));
      await flushPromises();

      expect(confirmation().exists()).toBe(false);
      expect(wrapper.find('input[type="text"]').element.value).toBe('Renamed');
      expect(updatePipeline).not.toHaveBeenCalled();
    });

    it('puts the stage back in its place when the removal is undone', async () => {
      await undoRemoval();

      expect(activeStageIds()).toEqual([2, 3, 4]);
      await submit();
      expect(confirmation().exists()).toBe(false);
      expect(savedStages().map(({ id }) => id)).toEqual([1, 2, 3, 4, 5, 6]);
    });

    it('keeps the other edits when the API refuses and the removal is undone', async () => {
      updatePipeline.mockRejectedValueOnce(new Error('Stage has deals'));
      await wrapper.find('input[type="text"]').setValue('Renamed');
      await submit();
      await confirmRemoval();

      expect(useAlert).toHaveBeenCalledWith('Stage has deals');
      expect(wrapper.find('form').exists()).toBe(true);

      await undoRemoval();
      await submit();

      expect(updatePipeline).toHaveBeenCalledTimes(2);
      expect(updatePipeline.mock.lastCall[0].name).toBe('Renamed');
      expect(savedStages().map(({ id }) => id)).toEqual([1, 2, 3, 4, 5, 6]);
    });

    it('forgets the removal when the pipeline is opened again', async () => {
      await wrapper.find('[data-icon="i-woot-edit-pen"]').trigger('click');
      await submit();

      expect(confirmation().exists()).toBe(false);
      expect(savedStages().map(({ id }) => id)).toEqual([1, 2, 3, 4, 5, 6]);
    });
  });

  it('removes a stage that was never saved without a confirmation', async () => {
    await openEditModal();

    await wrapper
      .find('[title="CRM.PIPELINES.SETTINGS.ADD_STAGE"]')
      .trigger('click');
    await removeActiveStage(3);
    await submit();

    expect(confirmation().exists()).toBe(false);
    expect(savedStages().map(({ id }) => id)).toEqual([1, 2, 3, 4, 5, 6]);
  });
});
