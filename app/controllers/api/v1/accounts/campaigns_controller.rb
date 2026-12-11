class Api::V1::Accounts::CampaignsController < Api::V1::Accounts::BaseController
  # Access comes first, so someone without it is told so instead of not finding the campaign.
  before_action :check_authorization
  before_action :campaign, except: [:index, :create, :audience_estimate]

  def index
    @campaigns = policy_scope(Current.account.campaigns)
  end

  def show; end

  def create
    @campaign = build_campaign
    
    if campaign_params[:attachments].present?
      campaign_params[:attachments].each do |uploaded_file|
        Rails.logger.info "[CAMPAIGN UPLOAD] Explicitly creating and uploading blob for #{uploaded_file.original_filename}..."
        begin
          blob = ActiveStorage::Blob.create_and_upload!(
            io: uploaded_file.open,
            filename: uploaded_file.original_filename,
            content_type: uploaded_file.content_type
          )
          @campaign.attachments.attach(blob)
          Rails.logger.info "[CAMPAIGN UPLOAD] ✅ Uploaded successfully: Blob ID #{blob.id}"
        rescue => e
          Rails.logger.error "[CAMPAIGN UPLOAD] ❌ FAILED to upload: #{e.class} - #{e.message}"
        end
      end
    end

    @campaign.save!

    Campaigns::TriggerOneoffCampaignJob.perform_later(@campaign) if @campaign.one_off? && @campaign.scheduled_at <= Time.now.utc
  end

  def update
    @campaign.with_lock do
      # Paused exists only in this fork, and a paused campaign can still be resumed, stopped or edited.
      if @campaign.one_off? && (@campaign.processing? || @campaign.completed?)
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
