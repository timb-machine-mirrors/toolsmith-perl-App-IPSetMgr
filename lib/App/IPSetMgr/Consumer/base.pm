#!/usr/bin/perl
#################################################################
#################################################################

use strict;

#################################################################
#################################################################
##
## base class for Consumer types

package App::IPSetMgr::Consumer::base;

$App::IPSetMgr::Consumer::base::VERSION = '1.1';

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

            # we are running in live mode.
            # all operations must be immediate
            'live'      => 0,

            # we are running in test mode
            # no real ipsets/nfsets/nmh-arenas should be updated
            'dummy'     => 0,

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
calculate_set_size
{
    my $self = shift;
    my $count = shift;
    my $expansion = shift || 65536;
    my $explicit_max = shift || 0;

    my ($e,$maxelem,$mod,$halfmod);


    if ( $explicit_max )
    {
        $maxelem = $explicit_max;
    }
    else
    {

        $mod     = 65536;
        $halfmod = 32768;

        # How much room to allow for expansion
        $e = $expansion;
        $e = $mod
            if $e < $mod;
        # and make it modulo $mod;
        $e = int($e / $mod) * $mod;

        if ( $count < $halfmod )
        {
            $maxelem = $mod;
        }
        else
        {
            $maxelem = ( (int($count / $mod) + 1 ) * $mod ) + $e;
        }
    }
    return $maxelem;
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
