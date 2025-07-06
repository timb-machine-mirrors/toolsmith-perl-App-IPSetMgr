#!/usr/bin/perl
#################################################################
#################################################################

use strict;

#################################################################
#################################################################
##
## base class for Consumer types

package App::IPSetMgr::Consumer::base;

use App::IPSetMgr::Common::core;
use base qw(App::IPSetMgr::Common::core);

sub
new
{
    my $protoverse = shift;
    my $class      = ref($protoverse) || $protoverse;
    my $self = $class->SUPER::new( shift || {}, @_,
            {

            'name'      => undef,
            'type'      => undef,
            '_bulk'      => undef,

            # The db setname which provides the entries
            'setname'   => undef,

            # These are the counts of the ip_entries
            # we set these on bulkload
            # and increment in live mode
            '_count'    => undef,
            '_count_4'  => undef,
            '_count_6'  => undef,

            # these are records of the in-core limits of the set
            # allowing tracking of increase and recreating larger
            # if they grow excessively
            '_size'     => undef,
            '_size_4'   => undef,
            '_size_6'   => undef,

            'live'      => 0,

            }
            );

    return $self;
}

sub
start
{
    my $self = shift;
    print "Set: ", $self->name, " Start\n";
}

sub
apply
{
    my $self = shift;
    foreach (@_)
    {
        print "Set: ", $self->name, " add $_\n";
    }
    return 1;
}

sub
finish
{
    my $self = shift;
    print "Set: ", $self->name, " Finish\n";
}

sub
current_sizes
{
    my $self = shift;
    my $counts = shift;
    $self->_count_4( $counts->{'4'} );
    $self->_count_6( $counts->{'6'} );
    $self->_count( $counts->{'4'} + $counts->{'6'} );
}

sub
maximum_sizes
{
    my $self = shift;
    my $sizes = shift;
    $self->_size_4( $sizes->{'4'} );
    $self->_size_6( $sizes->{'6'} );
    $self->_size( $sizes->{'4'} + $sizes->{'6'} );
}

sub
prepare_load
{
    my $self = shift;
    my $counts = shift;
    $self->current_sizes( $counts )
        if $counts;
    # perform initialisation actions required prior to loading multiple entries
}

sub
load_entries
{
    my $self = shift;
    my $family = shift;
    my $rows = shift;
    # perform bulk load of rows.
    # family should be '4' or '6'
}

sub
complete_load
{
    my $self = shift;
    # perform post load steps
}

sub
live_mode
{
    my $self = shift;
    my $enable = shift;
    # prepare for live data
    $self->live( $enable );
}

1;


#################################################################
#################################################################

__END__

#################################################################
#################################################################


#################################################################
## vi: sw=4 et
#################################################################
