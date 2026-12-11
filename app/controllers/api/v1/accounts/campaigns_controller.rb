class Api::V1::Accounts::CampaignsController < Api::V1::Accounts::BaseController
  # processing is set by the sender alone, when a delivery run starts.
  REQUESTABLE_STATUSES = %w[active paused completed].freeze
  # A processing campaign is sending: it only takes a pause or a stop, which its next delivery step honours.
  STATUSES_WHILE_PROCESSING = %w[paused completed].freeze

  # Access comes first, so someone without it is told so instead of not finding the campaign.
  before_action :check_authorization
  before_action :campaign, except: [:index, :create, :audience_estimate]
  before_action :validate_requested_status, only: [:create, :update]

  def index
    @campaigns = policy_scope(Current.account.campaigns)
  end

  def show; end

  def create
    @campaign = build_campaign
    blobs = upload_attachments
    if blobs.nil?
      render json: { error: 'The attachment could not be uploaded' }, status: :unprocessable_entity
      return
    end

    @campaign.attachments.attach(blobs) if blobs.any?
    @campaign.save!

    Campaigns::TriggerOneoffCampaignJob.perform_later(@campaign) if @campaign.one_off? && @campaign.scheduled_at <= Time.now.utc
  end

  def update
    @campaign.with_lock do
      # Paused exists only in this fork, and a paused campaign can still be resumed, stopped or edited.
      if @campaign.one_off? && update_blocked?
        render json: { error: 'The campaign has already started' }, status: :unprocessable_entity
      else
        # The audience keeps its agent, so an admin editing the campaign does not redirect it to their own leads.
        audience_owner_id = @campaign.audience_assignee_id || Current.user.id
        @campaign.assign_attributes(campaign_params)
        @campaign.assign_audience_to(audience_owner_id)
        @campaign.save!
      end
    end
  end

  def destroy
    @campaign.destroy!
    head :ok
  end

  def audience_estimate
    estimate_params = audience_estimate_params
    resolver = Campaigns::AudienceResolver.new(
      account: Current.account,
      inbox_id: estimate_params[:inbox_id],
      target_type: estimate_params[:target_type],
      label_ids: estimate_params[:label_ids],
      stage_ids: estimate_params[:stage_ids],
      assignee_id: estimate_params[:assignee_id]
    )

    render json: { count: resolver.recipients.count }
  end

  private

  # permit drops malformed ids, so a dropped filter is rejected instead of silently changing who is counted.
  def audience_estimate_params
    permitted = params.permit(:inbox_id, :target_type, :assignee_id, label_ids: [], stage_ids: [])
    %i[label_ids stage_ids assignee_id].each do |key|
      raise ActionController::ParameterMissing, key if params.key?(key) && !permitted.key?(key)
    end

    permitted
  end

  def campaign
    @campaign ||= policy_scope(Current.account.campaigns).find_by!(display_id: params[:id])
  end

  def validate_requested_status
    requested_status = campaign_params[:campaign_status]
    return if requested_status.nil? || REQUESTABLE_STATUSES.include?(requested_status)

    render json: { error: 'Invalid campaign status' }, status: :unprocessable_entity
  end

  def update_blocked?
    return true if @campaign.completed?
    return false unless @campaign.processing?

    !pause_or_stop_while_sending?
  end

  # Only the WhatsApp sender rereads the campaign before each message; an SMS campaign sends in one pass,
  # so a pause there would be reported and never honoured.
  def pause_or_stop_while_sending?
    Whatsapp::OneoffCampaignService::INBOX_TYPES.include?(@campaign.inbox.inbox_type) &&
      campaign_params.keys == ['campaign_status'] &&
      STATUSES_WHILE_PROCESSING.include?(campaign_params[:campaign_status])
  end

  # Uploads before the campaign is saved, so a failed upload rejects the request instead of sending the
  # campaign without its file. Returns nil when an upload fails.
  def upload_attachments
    Array(campaign_params[:attachments]).map do |uploaded_file|
      ActiveStorage::Blob.create_and_upload!(
        io: uploaded_file.open,
        filename: uploaded_file.original_filename,
        content_type: uploaded_file.content_type
      )
    end
  rescue StandardError => e
    Rails.logger.error "[CAMPAIGN UPLOAD] Failed to upload an attachment: #{e.class} - #{e.message}"
    nil
  end

  def build_campaign
    new_campaign = Current.account.campaigns.new(campaign_params.except(:attachments))
    new_campaign.created_by = Current.user
    new_campaign.assign_audience_to(Current.user.id)
    new_campaign
  end

  def campaign_params
    params.require(:campaign).permit(:title, :description, :message, :enabled, :trigger_only_during_business_hours, :inbox_id, :sender_id,
                                     :scheduled_at, :cadence_interval, :pause_after, :campaign_status,
                                     audience: [:type, :id, :value], trigger_rules: {}, template_params: {}, attachments: [])
  end
end
