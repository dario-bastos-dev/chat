<script>
import { mapGetters, mapActions } from 'vuex';
import draggable from 'vuedraggable';
import Avatar from 'dashboard/components-next/avatar/Avatar.vue';
import DealForm from './components/DealForm.vue';
import BulkLabelsModal from './components/BulkLabelsModal.vue';
import KanbanSortMenu from './components/KanbanSortMenu.vue';
import KanbanFiltersPanel from './components/KanbanFiltersPanel.vue';
import {
  DEAL_SORTS,
  DEFAULT_DEAL_SORT,
  sortFollowsActivity,
} from 'dashboard/helper/dealSort';
import { useUISettings } from 'dashboard/composables/useUISettings';
import BulkAttributesModal from './components/BulkAttributesModal.vue';
import BulkScheduleModal from './components/BulkScheduleModal.vue';
import DealDrawer from './components/DealDrawer.vue';
import KanbanSkeleton from './components/KanbanSkeleton.vue';
import { formatDistanceToNow } from 'date-fns';
import { ptBR } from 'date-fns/locale';
import {
  formatDealValue,
  formatDealValueCompact,
} from 'dashboard/helper/crmCurrency';
import { emitter } from 'shared/helpers/mitt';
import { BUS_EVENTS } from 'shared/constants/busEvents';
import { FILE_ATTRIBUTE_TYPE } from 'dashboard/routes/dashboard/settings/attributes/constants';

const emptyFilters = () => ({
  stageId: null,
  assigneeId: null,
  status: null,
  tag: null,
  minValue: null,
  maxValue: null,
  createdFrom: '',
  createdTo: '',
  customFieldKey: null,
  customFieldValue: '',
});

export default {
  name: 'DealsKanban',
  components: {
    Draggable: draggable,
    DealForm,
    BulkLabelsModal,
    KanbanSortMenu,
    KanbanFiltersPanel,
    BulkAttributesModal,
    BulkScheduleModal,
    DealDrawer,
    KanbanSkeleton,
    Avatar,
  },
  setup() {
    const { uiSettings, updateUISettings } = useUISettings();
    return { uiSettings, updateUISettings };
  },
  data() {
    return {
      showCreateDealModal: false,
      showDealDrawer: false,
      showPipelineDropdown: false,
      selectedDeal: null,
      selectedStageId: null,
      searchQuery: '',
      showFilters: false,
      filters: emptyFilters(),
      selectedDealIds: [],
      showBulkActionsDropdown: false,
      showBulkMoveModal: false,
      bulkMoveExpandedPipelineId: null,
      showBulkLabelModal: false,
      showBulkAttributesModal: false,
      showBulkScheduleModal: false,
      isBulkScheduling: false,
      showDeleteModal: false,
      isBulkDelete: false,
      filterDebounce: null,
      realtimeDebounce: null,
      // Recarga em tempo real que chegou no meio de um arrasto: trocar as
      // colunas por baixo do draggable fazia o card voltar ou sumir.
      isDragging: false,
      refetchAfterDrag: false,
    };
  },
  computed: {
    ...mapGetters({
      currentPipeline: 'pipelines/getCurrentPipeline',
      allPipelines: 'pipelines/getPipelines',
      boardStages: 'deals/getBoardStages',
      boardTotal: 'deals/getBoardTotal',
      boardValue: 'deals/getBoardValue',
      boardCurrency: 'deals/getBoardCurrency',
      weightedForecast: 'deals/getWeightedForecast',
      isStageLoading: 'deals/isStageLoading',
      dealsUIFlags: 'deals/getUIFlags',
      allLabels: 'labels/getLabels',
      boardAssignees: 'deals/getBoardAssignees',
      boardHasUnassigned: 'deals/getBoardHasUnassigned',
      dealAttributes: 'attributes/getDealAttributes',
    }),
    pipelineId() {
      return Number(this.$route.params.pipelineId);
    },
    stages() {
      return this.currentPipeline?.stages || [];
    },
    isLoading() {
      return (
        !this.showDealDrawer &&
        this.dealsUIFlags.isFetching &&
        this.boardStages.length === 0
      );
    },
    totalDeals() {
      return this.boardTotal;
    },
    // Todos os negocios ja carregados no board, para selecao e exportacao.
    loadedDeals() {
      return this.boardStages.flatMap(stage => stage.deals);
    },
    // As opcoes vem das definicoes de atributo da conta. Deriva-las dos cards ja
    // carregados fazia o seletor sumir justamente quando o filtro nao retornava
    // nada, deixando o filtro aplicado sem como ajusta-lo.
    availableCustomFields() {
      return (this.dealAttributes || [])
        .filter(
          attribute => attribute.attributeDisplayType !== FILE_ATTRIBUTE_TYPE
        )
        .map(attribute => ({
          key: attribute.attributeKey,
          name: attribute.attributeDisplayName,
          type: attribute.attributeDisplayType,
          values: attribute.attributeValues || [],
        }));
    },
    // Os selecionados que ainda estao carregados. A selecao sobrevive a um
    // refetch, entao um id pode nao ter mais card correspondente.
    selectedDeals() {
      return this.loadedDeals.filter(deal =>
        this.selectedDealIds.includes(deal.id)
      );
    },
    // Nao conta como filtro ativo nem e zerado pelo "Limpar": e uma preferencia
    // fixa de visualizacao, como a ordenacao da lista de conversas.
    sortBy: {
      get() {
        return this.uiSettings?.deals_kanban_sort_by || DEFAULT_DEAL_SORT;
      },
      set(value) {
        this.updateUISettings({ deals_kanban_sort_by: value });
      },
    },
    isManualSort() {
      return this.sortBy === DEAL_SORTS.MANUAL;
    },
    activeFilterCount() {
      return [
        this.filters.stageId,
        this.filters.tag,
        this.filters.customFieldKey && this.filters.customFieldValue,
        this.filters.minValue || this.filters.maxValue,
        this.filters.assigneeId,
        this.filters.status,
        this.filters.createdFrom || this.filters.createdTo,
      ].filter(Boolean).length;
    },
    boardFilters() {
      return {
        q: this.searchQuery || undefined,
        stage_id: this.filters.stageId || undefined,
        label: this.filters.tag || undefined,
        custom_field_key: this.filters.customFieldKey || undefined,
        custom_field_value: this.filters.customFieldValue || undefined,
        min_value: this.filters.minValue || undefined,
        max_value: this.filters.maxValue || undefined,
        assignee_id: this.filters.assigneeId || undefined,
        status: this.filters.status || undefined,
        created_from: this.createdFromBoundary,
        created_to: this.createdToBoundary,
        sort: this.sortBy,
      };
    },
    // O input de data entrega o dia sem fuso; os limites viram instantes no fuso
    // de quem filtra, para "criado em 10/09" valer o dia 10 local e nao o de UTC.
    createdFromBoundary() {
      if (!this.filters.createdFrom) return undefined;
      return new Date(`${this.filters.createdFrom}T00:00:00`).toISOString();
    },
    createdToBoundary() {
      if (!this.filters.createdTo) return undefined;
      return new Date(`${this.filters.createdTo}T23:59:59.999`).toISOString();
    },
    isAllFilteredDealsSelected() {
      if (this.loadedDeals.length === 0) return false;
      return this.selectedDeals.length === this.loadedDeals.length;
    },
  },
  watch: {
    pipelineId(newId, oldId) {
      if (newId && newId !== oldId) {
        this.clearAllFilters();
        this.showPipelineDropdown = false;
        this.showFilters = false;
        this.loadData();
      }
    },
    '$route.query.deal': function openLinkedDealOnChange() {
      this.openLinkedDeal();
    },
    // Filtros rodam no backend: qualquer mudanca recarrega o board. O debounce
    // evita uma requisicao por tecla digitada.
    boardFilters: {
      deep: true,
      handler() {
        clearTimeout(this.filterDebounce);
        this.filterDebounce = setTimeout(() => this.fetchBoardData(), 300);
      },
    },
  },
  mounted() {
    this.loadData();
    this.openLinkedDeal();
    document.addEventListener('click', this.handleClickOutside);
    document.addEventListener('click', this.handleClickOutsideBulk);
    emitter.on(BUS_EVENTS.DEAL_CHANGED, this.onRemoteDealChange);
    emitter.on(BUS_EVENTS.DEAL_ACTIVITY, this.onRemoteDealActivity);
  },
  beforeUnmount() {
    emitter.off(BUS_EVENTS.DEAL_CHANGED, this.onRemoteDealChange);
    emitter.off(BUS_EVENTS.DEAL_ACTIVITY, this.onRemoteDealActivity);
    clearTimeout(this.realtimeDebounce);
    clearTimeout(this.filterDebounce);
    document.removeEventListener('click', this.handleClickOutside);
    document.removeEventListener('click', this.handleClickOutsideBulk);
  },
  methods: {
    ...mapActions({
      fetchPipeline: 'pipelines/show',
      fetchPipelines: 'pipelines/get',
      fetchBoard: 'deals/fetchBoard',
      loadMoreForStage: 'deals/loadMoreForStage',
      moveDeal: 'deals/move',
      fetchLabels: 'labels/get',
      fetchAttributes: 'attributes/get',
      deleteDeal: 'deals/delete',
      updateDeal: 'deals/update',
      importDealsFile: 'deals/importFile',
      scheduleDealMessages: 'deals/scheduleMessages',
    }),
    async loadData() {
      await Promise.all([
        this.fetchPipeline(this.pipelineId),
        this.fetchPipelines(),
        this.fetchLabels(),
        this.fetchAttributes(),
      ]);
      await this.fetchBoardData();
    },
    // Uma rajada de eventos (import, movimentacao em lote) vira um refetch so.
    // A recarga mantem as paginas ja carregadas e espera o fim de um arrasto.
    onRemoteDealChange() {
      clearTimeout(this.realtimeDebounce);
      this.realtimeDebounce = setTimeout(() => {
        if (this.isDragging) {
          this.refetchAfterDrag = true;
          return;
        }
        this.fetchBoardData({ keepLoaded: true });
      }, 1500);
    },
    // Mensagens so mudam a ordem das colunas quando ela segue a atividade.
    onRemoteDealActivity() {
      if (sortFollowsActivity(this.sortBy)) this.onRemoteDealChange();
    },
    async fetchBoardData({ keepLoaded = false } = {}) {
      try {
        await this.fetchBoard({
          pipelineId: this.pipelineId,
          filters: this.boardFilters,
          keepLoaded,
        });
      } catch (error) {
        this.$toast.error(this.$t('CRM.DEALS.LOAD_ERROR'));
      }
    },
    async loadMore(stage) {
      try {
        await this.loadMoreForStage({
          stageId: stage.id,
          filters: {
            pipelineId: this.pipelineId,
            q: this.searchQuery || undefined,
            label: this.filters.tag || undefined,
            customFieldKey: this.filters.customFieldKey || undefined,
            customFieldValue: this.filters.customFieldValue || undefined,
            minValue: this.filters.minValue || undefined,
            maxValue: this.filters.maxValue || undefined,
            assigneeId: this.filters.assigneeId || undefined,
            status: this.filters.status || undefined,
            createdFrom: this.createdFromBoundary,
            createdTo: this.createdToBoundary,
            sort: this.sortBy,
          },
        });
      } catch (error) {
        this.$toast.error(this.$t('CRM.DEALS.LOAD_ERROR'));
      }
    },
    // Carrega a proxima pagina ao chegar perto do fim da coluna.
    onStageScroll(event, stage) {
      const el = event.target;
      const nearBottom = el.scrollHeight - el.scrollTop - el.clientHeight < 120;
      if (!nearBottom) return;
      if (stage.deals.length >= stage.total_count) return;
      if (this.isStageLoading(stage.id)) return;

      this.loadMore(stage);
    },
    getTagColor(title) {
      const label = this.allLabels?.find(l => l.title === title);
      return label ? label.color : '#3b82f6';
    },
    togglePipelineDropdown() {
      this.showPipelineDropdown = !this.showPipelineDropdown;
    },
    handleClickOutside(event) {
      const dropdown = this.$refs.pipelineDropdown;
      if (dropdown && !dropdown.contains(event.target)) {
        this.showPipelineDropdown = false;
      }
    },
    switchPipeline(pipeline) {
      this.showPipelineDropdown = false;
      if (pipeline.id === this.pipelineId) return;
      this.$router.push({
        name: 'deals_kanban',
        params: {
          accountId: this.$route.params.accountId,
          pipelineId: pipeline.id,
        },
      });
    },
    toggleSelectAllFiltered() {
      if (this.isAllFilteredDealsSelected) {
        // Deselect only the currently filtered/displayed deals
        const filteredIds = this.loadedDeals.map(deal => deal.id);
        this.selectedDealIds = this.selectedDealIds.filter(
          id => !filteredIds.includes(id)
        );
      } else {
        // Select all currently filtered/displayed deals (union with existing selection)
        const filteredIds = this.loadedDeals.map(deal => deal.id);
        const union = new Set([...this.selectedDealIds, ...filteredIds]);
        this.selectedDealIds = Array.from(union);
      }
    },
    deleteSelectedDeals() {
      this.showBulkActionsDropdown = false;
      this.isBulkDelete = true;
      this.showDeleteModal = true;
    },
    closeDeleteModal() {
      this.showDeleteModal = false;
      this.isBulkDelete = false;
    },
    async confirmDeleteDeal() {
      this.closeDeleteModal();
      try {
        await Promise.all(this.selectedDealIds.map(id => this.deleteDeal(id)));
        this.$toast.success(this.$t('CRM.BULK.DELETE_SUCCESS'));
        this.selectedDealIds = [];
        this.fetchBoardData();
      } catch (error) {
        this.$toast.error(this.$t('CRM.BULK.DELETE_ERROR'));
      }
    },
    clearSelection() {
      this.selectedDealIds = [];
    },
    clearAllFilters() {
      this.searchQuery = '';
      this.filters = emptyFilters();
      this.selectedDealIds = [];
    },
    // Fora da ordem manual so mudar de etapa importa: a coluna se reordena
    // sozinha. Na manual, a posicao e guardada entre os cards vizinhos.
    onDragStart() {
      this.isDragging = true;
    },
    async onDragEnd(event) {
      this.isDragging = false;
      await this.saveDrop(event);
      if (!this.refetchAfterDrag) return;

      this.refetchAfterDrag = false;
      this.fetchBoardData({ keepLoaded: true });
    },
    async saveDrop(event) {
      const dealId = Number(event.item.getAttribute('data-deal-id'));
      const fromStageId = Number(event.from.getAttribute('data-stage-id'));
      const newStageId = Number(event.to.getAttribute('data-stage-id'));
      if (!dealId || !newStageId) return;

      const sameStage = fromStageId === newStageId;
      if (
        sameStage &&
        (!this.isManualSort || event.oldIndex === event.newIndex)
      )
        return;

      try {
        await this.moveDeal({
          id: dealId,
          fromStageId,
          stageId: newStageId,
          sort: this.sortBy,
          ...(this.isManualSort && this.dropNeighbors(newStageId, dealId)),
        });
      } catch (error) {
        this.$toast.error(this.$t('CRM.DEALS.MOVE_ERROR'));
        // Reload deals on error
        this.fetchBoardData();
      }
    },
    // O draggable ja pos o card no array da coluna de destino quando o drag
    // termina, entao os vizinhos sao os que ficaram ao lado dele ali.
    dropNeighbors(stageId, dealId) {
      const deals =
        this.boardStages.find(stage => stage.id === stageId)?.deals || [];
      const index = deals.findIndex(deal => deal.id === dealId);
      return {
        previousDealId: deals[index - 1]?.id ?? null,
        nextDealId: deals[index + 1]?.id ?? null,
      };
    },
    openCreateDealModal(stageId = null) {
      this.selectedStageId = stageId || this.stages[0]?.id;
      this.showCreateDealModal = true;
    },
    closeCreateDealModal() {
      this.showCreateDealModal = false;
      this.selectedStageId = null;
    },
    onDealCreated() {
      this.closeCreateDealModal();
      this.fetchBoardData();
    },
    openDealDrawer(deal) {
      this.selectedDeal = deal;
      this.showDealDrawer = true;
    },
    // Notification links (`?deal=<id>`) open the deal drawer directly.
    async openLinkedDeal() {
      const dealId = Number(this.$route.query.deal);
      if (!dealId) return;

      try {
        const deal = await this.$store.dispatch('deals/show', dealId);
        this.openDealDrawer(deal);
      } catch (error) {
        this.$toast.error(this.$t('CRM.DEALS.LINKED_DEAL_ERROR'));
      }
    },
    closeDealDrawer() {
      if (this.$route.query.deal) {
        const query = { ...this.$route.query };
        delete query.deal;
        this.$router.replace({ query });
      }
      this.showDealDrawer = false;
      setTimeout(() => {
        if (!this.showDealDrawer) {
          this.selectedDeal = null;
        }
      }, 250);
    },
    onDealUpdated() {
      this.fetchBoardData();
    },
    onDealDeleted() {
      this.closeDealDrawer();
      this.fetchBoardData();
    },

    formatDate(date) {
      return formatDistanceToNow(new Date(date), {
        addSuffix: true,
        locale: ptBR,
      });
    },
    currencyValue(value) {
      return formatDealValue(value, this.boardCurrency);
    },
    compactValue(value) {
      return formatDealValueCompact(value, this.boardCurrency);
    },
    openBulkLabelModal() {
      this.showBulkActionsDropdown = false;
      this.showBulkLabelModal = true;
    },
    openBulkAttributesModal() {
      this.showBulkActionsDropdown = false;
      this.showBulkAttributesModal = true;
    },
    openBulkScheduleModal() {
      this.showBulkActionsDropdown = false;
      this.showBulkScheduleModal = true;
    },
    // Etiquetas e atributos personalizados sao gravados inteiros pelo update do
    // negocio, entao cada payload parte do que o card ja tem. Um selecionado que
    // saiu da pagina fica de fora: sem o objeto em maos, o payload iria vazio e
    // apagaria o que esta no servidor.
    async runBulkUpdate(payloadFor, successKey, errorKey) {
      const deals = this.selectedDeals;
      if (deals.length === 0) {
        this.$toast.info(this.$t('CRM.BULK.NOTHING_TO_APPLY'));
        return;
      }

      const results = await Promise.allSettled(
        deals.map(deal => this.updateDeal({ id: deal.id, ...payloadFor(deal) }))
      );
      const failed = results.filter(
        result => result.status === 'rejected'
      ).length;

      this.selectedDealIds = [];
      this.fetchBoardData();

      if (failed > 0) {
        this.$toast.error(this.$t(errorKey, { count: failed }));
      } else {
        this.$toast.success(this.$t(successKey, { count: deals.length }));
      }
    },
    applyBulkLabels(labels) {
      this.showBulkLabelModal = false;
      return this.runBulkUpdate(
        deal => ({ labels: [...new Set([...(deal.labels || []), ...labels])] }),
        'CRM.BULK.LABELS_SUCCESS',
        'CRM.BULK.LABELS_ERROR'
      );
    },
    applyBulkAttributes(changes) {
      this.showBulkAttributesModal = false;
      return this.runBulkUpdate(
        deal => ({
          custom_attributes: { ...(deal.custom_attributes || {}), ...changes },
        }),
        'CRM.BULK.ATTRIBUTES_SUCCESS',
        'CRM.BULK.ATTRIBUTES_ERROR'
      );
    },
    async applyBulkSchedule({ title, content, scheduledAt }) {
      this.isBulkScheduling = true;
      try {
        const result = await this.scheduleDealMessages({
          dealIds: this.selectedDealIds,
          sort: this.sortBy,
          title,
          content,
          scheduledAt: new Date(scheduledAt).toISOString(),
        });
        this.showBulkScheduleModal = false;
        this.notifyScheduleResult(result);
        this.selectedDealIds = [];
      } catch (error) {
        this.$toast.error(this.$t('CRM.BULK.SCHEDULE_ERROR'));
      } finally {
        this.isBulkScheduling = false;
      }
    },
    // Numa acao sobre dezenas de cards, so o numero de agendadas esconde os
    // negocios que ficaram de fora e o motivo de cada um.
    notifyScheduleResult(result) {
      this.$toast.success(
        this.$t('CRM.BULK.SCHEDULE_SUCCESS', { count: result.scheduled_count })
      );

      const skipped = {
        noConversation: result.skipped_without_conversation.length,
        unauthorized: result.skipped_unauthorized.length,
        duplicateContact: result.skipped_duplicate_contact.length,
        alreadyScheduled: result.skipped_already_scheduled.length,
        failed: result.failed.length,
      };
      const total = Object.values(skipped).reduce(
        (sum, count) => sum + count,
        0
      );
      if (total === 0) return;

      this.$toast.info(this.$t('CRM.BULK.SCHEDULE_SKIPPED', skipped));
    },
    toggleBulkActionsDropdown() {
      this.showBulkActionsDropdown = !this.showBulkActionsDropdown;
    },
    toggleBulkMovePipeline(pipelineId) {
      if (this.bulkMoveExpandedPipelineId === pipelineId) {
        this.bulkMoveExpandedPipelineId = null;
      } else {
        this.bulkMoveExpandedPipelineId = pipelineId;
      }
    },
    openBulkMoveModal() {
      this.showBulkActionsDropdown = false;
      this.showBulkMoveModal = true;
      this.bulkMoveExpandedPipelineId = this.allPipelines[0]?.id;
    },
    closeBulkMoveModal() {
      this.showBulkMoveModal = false;
      this.bulkMoveExpandedPipelineId = null;
    },
    async executeBulkMove(stageId) {
      this.closeBulkMoveModal();
      this.$toast.info(this.$t('CRM.BULK.MOVING'));
      try {
        await Promise.all(
          this.selectedDealIds.map(id =>
            this.updateDeal({
              id: id,
              stage_id: stageId,
            })
          )
        );
        this.$toast.success(this.$t('CRM.BULK.MOVE_SUCCESS'));
        this.selectedDealIds = [];
        this.fetchBoardData();
      } catch (error) {
        this.$toast.error(this.$t('CRM.BULK.MOVE_ERROR'));
      }
    },
    exportDeals() {
      this.showBulkActionsDropdown = false;
      const selectedDeals = this.selectedDeals;
      if (selectedDeals.length === 0) return;

      const headers = [
        'ID',
        'Negocio',
        'Valor',
        'Contato',
        'E-mail',
        'Telefone',
        'Pipeline',
        'Etapa',
        'Responsavel',
        'Status',
        'Criado Em',
      ];
      const rows = selectedDeals.map(d => [
        d.id,
        d.title || '',
        d.value ?? 0,
        d.contact?.name || '',
        d.contact?.email || '',
        d.contact?.phone_number || '',
        d.pipeline?.name || '',
        d.stage?.name || '',
        d.assignee?.name || '',
        d.status || '',
        d.created_at || '',
      ]);

      const csvContent =
        'data:text/csv;charset=utf-8,\uFEFF' +
        [
          headers.join(','),
          ...rows.map(e =>
            e.map(val => `"${String(val).replace(/"/g, '""')}"`).join(',')
          ),
        ].join('\n');

      const encodedUri = encodeURI(csvContent);
      const link = document.createElement('a');
      link.setAttribute('href', encodedUri);
      link.setAttribute(
        'download',
        `negocios_exportados_${new Date().getTime()}.csv`
      );
      document.body.appendChild(link);
      link.click();
      document.body.removeChild(link);
      this.$toast.success(this.$t('CRM.BULK.EXPORT_SUCCESS'));
    },
    importDeals() {
      this.showBulkActionsDropdown = false;
      this.$refs.importFileInput.click();
    },
    async handleCSVImport(event) {
      const file = event.target.files[0];
      event.target.value = '';
      if (!file) return;

      try {
        await this.importDealsFile(file);
        this.$toast.success(this.$t('CRM.IMPORT.QUEUED'));
      } catch (error) {
        this.$toast.error(this.$t('CRM.IMPORT.READ_ERROR'));
      }
    },
    handleClickOutsideBulk(event) {
      const dropdown = this.$refs.bulkActionsDropdown;
      if (dropdown && !dropdown.contains(event.target)) {
        this.showBulkActionsDropdown = false;
      }
    },
  },
};
</script>

<template>
  <div
    class="flex flex-col flex-1 h-full w-full max-w-full overflow-hidden min-w-0"
  >
    <!-- Header -->
    <div
      class="flex items-center justify-between px-4 py-3 border-b border-n-weak bg-n-solid-2 gap-4 shrink-0"
    >
      <div class="flex items-center gap-3 shrink-0">
        <!-- Pipeline selector dropdown -->
        <div ref="pipelineDropdown" class="relative">
          <button
            class="flex items-center gap-1.5 text-lg font-semibold text-n-slate-12 hover:text-n-brand transition-colors duration-150 cursor-pointer"
            @click="togglePipelineDropdown"
          >
            {{ currentPipeline?.name || $t('CRM.LOADING') }}
            <fluent-icon
              icon="chevron-down"
              size="16"
              class="transition-transform duration-200"
              :class="{ 'rotate-180': showPipelineDropdown }"
            />
          </button>
          <div
            v-if="showPipelineDropdown"
            class="absolute left-0 top-full mt-1 z-50 min-w-[220px] bg-n-solid-2 border border-n-weak rounded-lg shadow-lg overflow-hidden"
          >
            <button
              v-for="pipeline in allPipelines"
              :key="pipeline.id"
              class="flex items-center justify-between w-full px-3 py-2.5 text-sm text-left transition-colors duration-150"
              :class="
                pipeline.id === pipelineId
                  ? 'bg-n-brand/10 text-n-brand font-medium'
                  : 'text-n-slate-12 hover:bg-n-alpha-1'
              "
              @click="switchPipeline(pipeline)"
            >
              <span class="truncate">{{ pipeline.name }}</span>
              <span
                v-if="pipeline.is_default"
                class="text-[10px] text-n-amber-11 bg-n-amber-3 px-1.5 py-0.5 rounded-full ml-2 shrink-0"
              >
                {{ $t('CRM.PIPELINES.DEFAULT') }}
              </span>
            </button>
          </div>
        </div>
      </div>

      <!-- Search Input and Filters Toggle in the center -->
      <div class="flex flex-1 items-center gap-3 max-w-xl justify-center">
        <!-- Integrated Search & Filter Dropdown container -->
        <div class="flex flex-1 items-center gap-2 max-w-md w-full">
          <!-- Wrapper relative of search input so the dropdown has the exact same width -->
          <div class="relative flex-1 min-w-[240px]">
            <!-- Search bar with icon and text side-by-side -->
            <div
              class="flex items-center gap-2 bg-n-alpha-1 border border-n-weak rounded-lg px-3 focus-within:border-n-brand focus-within:ring-1 focus-within:ring-n-brand transition-colors duration-150 h-9"
            >
              <fluent-icon
                icon="search"
                size="16"
                class="text-n-slate-11 shrink-0"
              />
              <input
                v-model="searchQuery"
                type="text"
                :placeholder="$t('CRM.FILTERS.SEARCH_PLACEHOLDER')"
                class="w-full !py-1 text-sm !bg-transparent !border-0 !border-none !outline-none !focus:outline-none !focus:ring-0 !focus:border-none !focus-visible:outline-none !shadow-none text-n-slate-12 placeholder-n-slate-11 !h-full !p-0 !m-0 no-margin"
              />
            </div>

            <!-- Dropdown logo abaixo, da mesma largura da barra de pesquisa -->
            <transition
              enter-active-class="transition duration-150 ease-out"
              enter-from-class="opacity-0 translate-y-1"
              leave-active-class="transition duration-100 ease-in"
              leave-to-class="opacity-0 translate-y-1"
            >
              <KanbanFiltersPanel
                v-if="showFilters"
                v-model="filters"
                :stages="stages"
                :agents="boardAssignees"
                :show-unassigned="boardHasUnassigned"
                :labels="allLabels"
                :custom-fields="availableCustomFields"
                :has-active-filters="activeFilterCount > 0"
                @clear="clearAllFilters"
              />
            </transition>
          </div>

          <!-- Botão de filtro do mesmo tamanho da barra de pesquisa (h-9) -->
          <button
            class="flex items-center justify-center px-4 bg-n-alpha-1 border border-n-weak rounded-lg text-n-slate-11 hover:text-n-brand cursor-pointer hover:bg-n-alpha-2 transition-colors duration-150 h-9 shrink-0 gap-2 font-medium text-sm"
            :class="{
              'text-n-brand border-n-brand bg-n-brand/10': showFilters,
            }"
            @click="showFilters = !showFilters"
          >
            <fluent-icon icon="filter" size="14" />
            <span>{{ $t('CRM.FILTERS.LABEL') }}</span>
            <span
              v-if="activeFilterCount > 0"
              class="flex items-center justify-center w-4 h-4 text-[9px] font-bold text-white bg-n-brand rounded-full shrink-0"
            >
              {{ activeFilterCount }}
            </span>
          </button>

          <KanbanSortMenu v-model="sortBy" />
        </div>

        <!-- Clear Filters Link (outside input) -->
        <button
          v-if="activeFilterCount > 0 || searchQuery"
          class="flex items-center gap-1 px-2 text-xs font-semibold text-n-ruby-9 hover:text-n-ruby-10 cursor-pointer shrink-0"
          @click="clearAllFilters"
        >
          {{ $t('CRM.FILTERS.CLEAR_SHORT') }}
        </button>
      </div>

      <!-- Right side: Create Deal Button -->
      <div class="flex items-center gap-2 shrink-0">
        <button
          class="flex items-center gap-1.5 px-4 py-2 text-sm font-medium text-white bg-woot-500 hover:bg-woot-600 active:bg-woot-800 rounded-lg transition-colors duration-200"
          @click="openCreateDealModal"
        >
          <fluent-icon icon="add" size="14" />
          {{ $t('CRM.DEALS.CREATE') }}
        </button>
      </div>
    </div>

    <!-- Stats bar -->
    <div
      class="flex items-center justify-between px-4 py-2 border-b border-n-weak bg-n-solid-2 shrink-0 gap-4"
    >
      <div class="flex items-center gap-6">
        <div class="flex items-center gap-1.5 text-sm">
          <span class="text-n-slate-11">{{ $t('CRM.TOTAL_DEALS') }}:</span>
          <span class="font-semibold text-n-slate-12">{{ totalDeals }}</span>
        </div>
        <div class="flex items-center gap-1.5 text-sm">
          <span class="text-n-slate-11">{{ $t('CRM.TOTAL_VALUE') }}:</span>
          <span class="font-semibold text-n-slate-12">
            {{ currencyValue(boardValue) }}
          </span>
        </div>
        <div
          class="flex items-center gap-1.5 text-sm"
          :title="$t('CRM.DEALS.WEIGHTED_VALUE_HELP')"
        >
          <span class="text-n-slate-11">
            {{ $t('CRM.DEALS.WEIGHTED_VALUE') }}:
          </span>
          <span class="font-semibold text-n-teal-11">
            {{ currencyValue(weightedForecast) }}
          </span>
        </div>
      </div>

      <!-- Bulk Actions / Selection Controls -->
      <div class="flex items-center gap-4 text-sm shrink-0">
        <!-- Select All Checkbox -->
        <label
          class="flex items-center gap-2 text-xs font-medium text-n-slate-11 cursor-pointer select-none"
        >
          <input
            type="checkbox"
            :checked="isAllFilteredDealsSelected"
            class="w-3.5 h-3.5 rounded border-n-weak text-n-brand focus:ring-n-brand cursor-pointer"
            :disabled="loadedDeals.length === 0"
            @change="toggleSelectAllFiltered"
          />
          <span>{{ $t('CRM.BULK.SELECT_ALL') }}</span>
        </label>

        <!-- Botão Ações (Dropdown) -->
        <div ref="bulkActionsDropdown" class="relative">
          <button
            class="flex items-center gap-1.5 px-3 py-1.5 text-xs font-semibold text-n-slate-12 bg-n-alpha-1 hover:bg-n-alpha-2 border border-n-weak rounded-lg transition-colors duration-150 cursor-pointer h-8"
            @click="toggleBulkActionsDropdown"
          >
            <span>{{ $t('CRM.BULK.ACTIONS') }}</span>
            <fluent-icon icon="chevron-down" size="10" />
          </button>

          <div
            v-if="showBulkActionsDropdown"
            class="absolute right-0 top-full mt-1.5 z-50 min-w-[160px] bg-n-solid-2 border border-n-weak rounded-xl shadow-xl p-1.5 flex flex-col gap-0.5 text-left"
          >
            <!-- Opção Mover (Etapa e Pipeline) -->
            <button
              class="flex items-center gap-2 w-full px-2.5 py-2 text-xs font-medium text-n-slate-12 hover:bg-n-alpha-1 rounded-lg transition-colors cursor-pointer border-0 bg-transparent disabled:opacity-50 disabled:cursor-not-allowed"
              :disabled="selectedDealIds.length === 0"
              @click="openBulkMoveModal"
            >
              <fluent-icon
                icon="arrow-swap"
                size="12"
                class="text-n-slate-11"
              />
              <span>{{ $t('CRM.BULK.MOVE_STAGE') }}</span>
            </button>

            <!-- Opção Adicionar Etiquetas -->
            <button
              class="flex items-center gap-2 w-full px-2.5 py-2 text-xs font-medium text-n-slate-12 hover:bg-n-alpha-1 rounded-lg transition-colors cursor-pointer border-0 bg-transparent disabled:opacity-50 disabled:cursor-not-allowed"
              :disabled="selectedDealIds.length === 0"
              @click="openBulkLabelModal"
            >
              <fluent-icon icon="tag" size="12" class="text-n-slate-11" />
              <span>{{ $t('CRM.BULK.ADD_LABELS') }}</span>
            </button>

            <!-- Opção Preencher Atributos -->
            <button
              class="flex items-center gap-2 w-full px-2.5 py-2 text-xs font-medium text-n-slate-12 hover:bg-n-alpha-1 rounded-lg transition-colors cursor-pointer border-0 bg-transparent disabled:opacity-50 disabled:cursor-not-allowed"
              :disabled="
                selectedDealIds.length === 0 ||
                availableCustomFields.length === 0
              "
              @click="openBulkAttributesModal"
            >
              <fluent-icon icon="edit" size="12" class="text-n-slate-11" />
              <span>{{ $t('CRM.BULK.FILL_ATTRIBUTES') }}</span>
            </button>

            <!-- Opção Programar Mensagem -->
            <button
              class="flex items-center gap-2 w-full px-2.5 py-2 text-xs font-medium text-n-slate-12 hover:bg-n-alpha-1 rounded-lg transition-colors cursor-pointer border-0 bg-transparent disabled:opacity-50 disabled:cursor-not-allowed"
              :disabled="selectedDealIds.length === 0"
              @click="openBulkScheduleModal"
            >
              <fluent-icon
                icon="send-clock"
                size="12"
                class="text-n-slate-11"
              />
              <span>{{ $t('CRM.BULK.SCHEDULE_MESSAGE') }}</span>
            </button>

            <!-- Divisor -->
            <div class="h-[1px] bg-n-weak/30 my-1" />

            <!-- Opção Exportar -->
            <button
              class="flex items-center gap-2 w-full px-2.5 py-2 text-xs font-medium text-n-slate-12 hover:bg-n-alpha-1 rounded-lg transition-colors cursor-pointer border-0 bg-transparent disabled:opacity-50 disabled:cursor-not-allowed"
              :disabled="selectedDealIds.length === 0"
              @click="exportDeals"
            >
              <fluent-icon icon="share" size="12" class="text-n-slate-11" />
              <span>{{ $t('CRM.BULK.EXPORT') }}</span>
            </button>

            <!-- Opção Importar -->
            <button
              class="flex items-center gap-2 w-full px-2.5 py-2 text-xs font-medium text-n-slate-12 hover:bg-n-alpha-1 rounded-lg transition-colors cursor-pointer border-0 bg-transparent"
              @click="importDeals"
            >
              <fluent-icon
                icon="arrow-right-import"
                size="12"
                class="text-n-slate-11"
              />
              <span>{{ $t('CRM.BULK.IMPORT') }}</span>
            </button>

            <!-- Divisor -->
            <div class="h-[1px] bg-n-weak/30 my-1" />

            <!-- Opção Deletar -->
            <button
              class="flex items-center gap-2 w-full px-2.5 py-2 text-xs font-bold text-n-ruby-9 hover:bg-n-ruby-9/10 rounded-lg transition-colors cursor-pointer border-0 bg-transparent disabled:opacity-50 disabled:cursor-not-allowed"
              :disabled="selectedDealIds.length === 0"
              @click="deleteSelectedDeals"
            >
              <fluent-icon icon="delete" size="12" class="text-n-ruby-9" />
              <span>{{ $t('CRM.BULK.DELETE') }}</span>
            </button>
          </div>
        </div>

        <!-- Oculto Import Input -->
        <input
          ref="importFileInput"
          type="file"
          accept=".csv"
          class="hidden"
          @change="handleCSVImport"
        />

        <span
          v-if="selectedDealIds.length > 0"
          class="text-xs text-n-brand font-medium bg-n-brand/10 px-2 py-0.5 rounded-full"
        >
          {{ $t('CRM.BULK.SELECTED', { count: selectedDealIds.length }) }}
        </span>
        <button
          v-if="selectedDealIds.length > 0"
          class="text-xs text-n-slate-11 hover:text-n-slate-12 cursor-pointer font-medium border-0 bg-transparent"
          @click="clearSelection"
        >
          {{ $t('CRM.BULK.CANCEL') }}
        </button>
      </div>
    </div>

    <!-- Loading -->
    <KanbanSkeleton v-if="isLoading && !showDealDrawer" />

    <!-- Kanban Board — fills all remaining space -->
    <div
      v-else
      class="flex flex-1 gap-4 p-4 overflow-x-auto min-h-0 w-full max-w-full"
    >
      <div
        v-for="stage in boardStages"
        :key="stage.id"
        class="flex flex-col shrink-0 min-w-[17.5rem] w-[17.5rem] rounded-xl border border-n-weak bg-n-solid-2 overflow-hidden"
      >
        <!-- Stage Color Accent Bar -->
        <div
          class="h-1 w-full"
          :style="{ backgroundColor: stage.color || '#1f93ff' }"
        />

        <!-- Column header -->
        <div
          class="flex items-center justify-between px-3 py-2.5 border-b border-n-weak"
        >
          <div class="flex items-center gap-2">
            <h3 class="text-sm font-medium text-n-slate-12 m-0">
              {{ stage.name }}
            </h3>
            <span
              class="text-xs font-medium text-n-slate-11 bg-n-alpha-1 px-1.5 py-0.5 rounded-full"
            >
              {{ stage.total_count }}
            </span>
          </div>
          <span
            v-if="Number(stage.total_value) > 0"
            class="text-xs font-semibold text-n-slate-11 shrink-0"
          >
            {{ compactValue(stage.total_value) }}
          </span>
        </div>

        <!-- Progress bar -->
        <div class="h-0.5 bg-n-alpha-1">
          <div
            class="h-full transition-all duration-300"
            :style="{
              width: `${stage.win_probability || 0}%`,
              backgroundColor: stage.color || '#1f93ff',
            }"
          />
        </div>

        <!-- Draggable cards area — stretches to fill column -->
        <Draggable
          v-model="stage.deals"
          :group="{ name: 'deals' }"
          :sort="isManualSort"
          item-key="id"
          :data-stage-id="stage.id"
          class="flex-1 p-2 space-y-2 overflow-y-auto"
          ghost-class="opacity-50"
          @start="onDragStart"
          @end="onDragEnd"
          @scroll.passive="onStageScroll($event, stage)"
        >
          <template #item="{ element: deal }">
            <div
              :data-deal-id="deal.id"
              class="bg-n-solid-3 border border-n-weak rounded-lg p-3 cursor-pointer transition-all duration-200 hover:border-n-brand hover:shadow-md relative"
              :class="{
                'border-l-2 !border-l-n-ruby-9': deal.is_rotting,
              }"
              :title="
                deal.is_rotting
                  ? $t('CRM.DEALS.ROTTING_TOOLTIP', {
                      days: stage.rotting_days,
                    })
                  : null
              "
              tabindex="0"
              role="button"
              :aria-label="deal.title"
              @click="openDealDrawer(deal)"
              @keydown.enter="openDealDrawer(deal)"
              @keydown.space.prevent="openDealDrawer(deal)"
            >
              <!-- Checkbox de seleção individual -->
              <div class="absolute top-3.5 left-3.5" @click.stop>
                <input
                  v-model="selectedDealIds"
                  type="checkbox"
                  :value="deal.id"
                  class="w-3.5 h-3.5 rounded border-n-weak text-n-brand focus:ring-n-brand cursor-pointer"
                />
              </div>

              <!-- Avatar do Responsável na Extrema Direita -->
              <div
                v-if="deal.assignee"
                class="absolute right-3 top-[calc(50%-10px)] z-10"
              >
                <Avatar
                  :src="deal.assignee?.avatar_url"
                  :name="deal.assignee?.name"
                  :size="20"
                />
              </div>

              <!-- Conteúdo deslocado para não sobrepor o checkbox e o responsável -->
              <div class="pl-6 pr-7">
                <!-- Tags do Negócio no topo -->
                <div
                  v-if="deal.labels && deal.labels.length"
                  class="flex flex-wrap gap-1 mb-1.5"
                >
                  <span
                    v-for="label in deal.labels"
                    :key="label"
                    class="text-[9px] font-medium px-1.5 py-0.5 rounded"
                    :style="{
                      backgroundColor: `${getTagColor(label)}15`,
                      color: getTagColor(label),
                      border: `1px solid ${getTagColor(label)}30`,
                    }"
                  >
                    {{ label }}
                  </span>
                </div>

                <div class="flex items-start justify-between mb-1.5">
                  <span
                    class="text-sm font-medium text-n-slate-12 flex-1 mr-2 truncate"
                  >
                    {{ deal.title }}
                  </span>
                </div>
                <div class="flex items-center gap-1.5 mb-1.5">
                  <Avatar
                    :src="deal.contact?.avatar_url"
                    :name="deal.contact?.name"
                    :size="20"
                  />
                  <span class="text-xs text-n-slate-11 truncate">
                    {{ deal.contact?.name }}
                  </span>
                </div>
                <div class="flex items-center justify-between gap-2">
                  <span
                    v-if="Number(deal.value) > 0"
                    class="text-xs font-semibold text-n-slate-12"
                  >
                    {{ currencyValue(deal.value) }}
                  </span>
                  <span v-else />
                  <span
                    v-if="deal.last_activity_at"
                    class="text-[10px] text-n-slate-10"
                  >
                    {{ formatDate(deal.last_activity_at) }}
                  </span>
                </div>
              </div>
            </div>
          </template>
        </Draggable>

        <!-- Carregar mais: o total vem do banco, entao a coluna sabe quantos
             negocios ainda faltam mesmo sem te-los carregado -->
        <button
          v-if="stage.deals.length < stage.total_count"
          class="w-full py-2 text-xs font-medium text-n-slate-11 hover:text-n-brand border-t border-n-weak transition-colors duration-150 cursor-pointer disabled:opacity-50"
          :disabled="isStageLoading(stage.id)"
          @click="loadMore(stage)"
        >
          {{
            isStageLoading(stage.id)
              ? $t('CRM.DEALS.LOADING_MORE')
              : $t('CRM.DEALS.LOAD_MORE', {
                  count: stage.total_count - stage.deals.length,
                })
          }}
        </button>

        <!-- Add deal button -->
        <button
          class="flex items-center justify-center gap-1.5 w-full py-2.5 text-sm font-medium text-white bg-woot-500 hover:bg-woot-600 active:bg-woot-800 transition-colors duration-200 border-t border-n-weak rounded-b-xl"
          :aria-label="$t('CRM.DEALS.ADD_TO_STAGE', { stage: stage.name })"
          @click="openCreateDealModal(stage.id)"
        >
          <fluent-icon icon="add" size="14" />
          {{ $t('CRM.DEALS.ADD') }}
        </button>
      </div>
    </div>

    <!-- Create Deal Modal -->
    <woot-modal
      v-model:show="showCreateDealModal"
      :on-close="closeCreateDealModal"
    >
      <DealForm
        :pipeline="currentPipeline"
        :initial-stage-id="selectedStageId"
        @close="closeCreateDealModal"
        @created="onDealCreated"
      />
    </woot-modal>

    <!-- Deal Drawer -->
    <DealDrawer
      v-if="selectedDeal"
      :initial-deal="selectedDeal"
      :is-open="showDealDrawer"
      @close="closeDealDrawer"
      @updated="onDealUpdated"
      @deleted="onDealDeleted"
    />

    <!-- Delete Deal Modal -->
    <woot-delete-modal
      v-if="showDeleteModal"
      v-model:show="showDeleteModal"
      :title="
        isBulkDelete
          ? $t('CRM.BULK.DELETE_TITLE')
          : $t('CRM.DEALS.DELETE_TITLE')
      "
      :message="
        isBulkDelete
          ? $t('CRM.BULK.DELETE_MESSAGE', { count: selectedDealIds.length })
          : $t('CRM.DEALS.DELETE_CONFIRM')
      "
      :confirm-text="$t('CRM.DELETE') || 'Excluir'"
      :reject-text="$t('CRM.CANCEL') || 'Cancelar'"
      :on-confirm="confirmDeleteDeal"
      :on-close="closeDeleteModal"
    />

    <BulkLabelsModal
      v-model:show="showBulkLabelModal"
      :count="selectedDealIds.length"
      :labels="allLabels"
      @apply="applyBulkLabels"
    />

    <BulkAttributesModal
      v-model:show="showBulkAttributesModal"
      :count="selectedDealIds.length"
      :attributes="availableCustomFields"
      @apply="applyBulkAttributes"
    />

    <BulkScheduleModal
      v-model:show="showBulkScheduleModal"
      :count="selectedDealIds.length"
      :is-submitting="isBulkScheduling"
      @apply="applyBulkSchedule"
    />

    <!-- Bulk Move Stage Modal -->
    <woot-modal v-model:show="showBulkMoveModal" :on-close="closeBulkMoveModal">
      <div
        class="p-6 min-w-[400px] flex flex-col gap-4 bg-n-surface-2 text-n-slate-12"
      >
        <woot-modal-header :header-title="$t('CRM.BULK.MOVE_TITLE')" />

        <p class="text-xs text-n-slate-11 m-0">
          {{
            $t('CRM.BULK.MOVE_DESCRIPTION', { count: selectedDealIds.length })
          }}
        </p>

        <!-- Dropdown / Acordeão de Pipelines e Etapas -->
        <div
          class="border border-n-weak rounded-xl overflow-hidden p-2 bg-n-solid-2 max-h-72 overflow-y-auto flex flex-col gap-1.5"
        >
          <div
            v-for="pipeline in allPipelines"
            :key="pipeline.id"
            class="flex flex-col border border-n-weak/50 rounded-lg overflow-hidden bg-n-solid-3"
          >
            <!-- Nome do Pipeline (Acordeão Header) -->
            <button
              class="flex items-center justify-between w-full px-3 py-2 text-xs font-bold uppercase tracking-wider bg-n-solid-2 text-n-slate-11 hover:text-n-brand transition-colors cursor-pointer border-0 bg-transparent"
              @click="toggleBulkMovePipeline(pipeline.id)"
            >
              <span class="truncate">{{ pipeline.name }}</span>
              <fluent-icon
                icon="chevron-down"
                size="12"
                class="transition-transform duration-200 text-n-slate-10 shrink-0 ml-2"
                :class="{
                  'rotate-180': bulkMoveExpandedPipelineId === pipeline.id,
                }"
              />
            </button>

            <!-- Lista de Etapas (Acordeão Content) -->
            <div
              v-show="bulkMoveExpandedPipelineId === pipeline.id"
              class="flex flex-col gap-[5px] p-[5px] pb-[10px] bg-n-surface-1"
            >
              <button
                v-for="stage in pipeline.stages"
                :key="stage.id"
                class="flex items-center justify-between w-full px-3.5 py-2 text-xs text-left transition-all duration-150 cursor-pointer border-l-4 hover:brightness-95 active:brightness-90 text-n-slate-12 font-medium border-0 rounded-md"
                :style="{
                  backgroundColor: stage.color
                    ? `${stage.color}15`
                    : '#1f93ff15',
                  borderLeftColor: stage.color || '#1f93ff',
                }"
                @click="executeBulkMove(stage.id)"
              >
                <span>{{ stage.name }}</span>
                <span class="text-n-brand flex shrink-0 ml-2">
                  <fluent-icon icon="checkmark" size="12" />
                </span>
              </button>
            </div>
          </div>
        </div>

        <div class="flex justify-end gap-3 mt-4 border-t border-n-weak pt-4">
          <woot-button variant="clear" @click="closeBulkMoveModal">
            {{ $t('CRM.CANCEL') }}
          </woot-button>
        </div>
      </div>
    </woot-modal>
  </div>
</template>

<style lang="scss" scoped>
:deep(.modal-container),
:deep(.modal-container .deal-form),
:deep(.modal-container form) {
  &:has(.deal-form) {
    overflow: visible !important;
  }
}
</style>
