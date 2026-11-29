module Enterprise::CampaignPolicy
  def index?
    campaign_manage? || super
  end

  def update?
    campaign_manage? || super
  end

  def show?
    campaign_manage? || super
  end

  def create?
    campaign_manage? || super
  end

  def destroy?
    campaign_manage? || super
  end

  def audience_estimate?
    campaign_manage? || super
  end

  private

  def campaign_manage?
    @account_user&.custom_role&.permissions&.include?('campaign_manage') || false
  end
end
