class Api::V1::ClientsController < Api::InternalController
  before_action :set_client, only: %i[ update suspend reinstate ]

  def index
    clients = Client.includes(settlements: :positions).order(:name)
    clients = clients.active if ActiveModel::Type::Boolean.new.cast(params[:active])

    render json: { clients: clients.map { |client| Api::ClientSerializer.call(client) } }
  end

  def create
    @client = Client.create!(client_params)

    render_client(status: :created)
  end

  def update
    @client.update!(client_params)

    render_client
  end

  def suspend
    @client.suspend!

    render_client
  end

  def reinstate
    @client.reinstate!

    render_client
  end

  private

  def set_client
    @client = Client.find(params.expect(:id))
  end

  def render_client(status: :ok)
    render json: { client: Api::ClientSerializer.call(@client) }, status: status
  end

  def client_params
    params.expect(client: [ :name, :email ])
  end
end
